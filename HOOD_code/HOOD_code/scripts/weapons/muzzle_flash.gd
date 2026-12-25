class_name MuzzleFlash
extends Node3D

## Gunfire flash on a gun's Muzzle marker ([method attach]): two quads drawn
## by [code]shaders/muzzle_flash.gdshader[/code], a flame that turns round the
## barrel to face the camera and a star facing the camera, lit for
## [constant TAIL_SECONDS] per shot (the same at any frame rate, never fewer
## than [constant MIN_FRAMES] drawn frames) with a fresh size and shape. One per gun,
## made on its first shot and reused (rapid fire adds nothing), no tick while
## dark. Local look only: it rides the shot events every peer already plays
## (first-person [method PistolViewmodel.play_fire], third-person and NPC guns
## through [method CharacterVisual.puff_held_muzzle]).

const SHADER := preload("res://shaders/muzzle_flash.gdshader")
## Seconds a shot stays at full brightness.
const LIT_SECONDS := 0.03
## Seconds from the shot to dark (the dimmed tail runs from LIT_SECONDS).
const TAIL_SECONDS := 0.06
## Drawn frames a shot always gets, however fast the frame rate: one full,
## one dimmed.
const MIN_FRAMES := 2
## Brightness of the tail.
const TAIL_FADE := 0.5
## Flame quad: width across the barrel, length out along it (m, scale 1).
const SIDE_SIZE := Vector2(0.1, 0.26)
## Star quad side (m, scale 1).
const FACE_SIZE := 0.15

static var _side_mesh: QuadMesh
static var _face_mesh: QuadMesh

var _side: MeshInstance3D
var _face: MeshInstance3D
## Gun size (pistol 1, bigger guns more: the gun scene's `flash_scale`).
var size := 1.0
var _lit_frame := -100
var _lit_usec := 0


## A dark flash under [param marker], barrel along the marker's +Z
## ([param barrel_sign] 1, world / third-person guns) or -Z (-1, first-person
## guns), [param gun_size] times the pistol's.
static func attach(marker: Node3D, barrel_sign: float, gun_size: float = 1.0) -> MuzzleFlash:
	var flash := MuzzleFlash.new()
	flash.name = "MuzzleFlash"
	flash.size = gun_size
	if barrel_sign < 0.0:
		flash.rotation = Vector3(0.0, PI, 0.0)
	marker.add_child(flash)
	return flash


## Both quads lit in the scene once during the load ([method
## BuildController.warm_ghost_looks]), so the first shot never waits for the
## flash's pipelines.
static func warm_instance() -> MuzzleFlash:
	var flash := MuzzleFlash.new()
	flash.name = "MuzzleFlashWarm"
	flash._build()
	flash._light(1.0)
	flash.set_process(false)
	return flash


func _init() -> void:
	visible = false
	set_process(false)


## One shot: lit now with a new size and shape, dimmed after
## [constant LIT_SECONDS], dark after [constant TAIL_SECONDS] (and at least
## [constant MIN_FRAMES] frames).
func fire() -> void:
	if _side == null:
		_build()
	var s := size * randf_range(0.8, 1.2)
	scale = Vector3(s * randf_range(0.85, 1.15), s, s * randf_range(0.8, 1.3))
	var shape := randf()
	_side.set_instance_shader_parameter(&"seed", shape)
	_face.set_instance_shader_parameter(&"seed", shape)
	_light(1.0)
	_lit_frame = Engine.get_process_frames()
	_lit_usec = Time.get_ticks_usec()
	set_process(true)


func is_lit() -> bool:
	return visible


func _process(_delta: float) -> void:
	var frames := Engine.get_process_frames() - _lit_frame
	var seconds := float(Time.get_ticks_usec() - _lit_usec) / 1000000.0
	if frames >= MIN_FRAMES and seconds >= TAIL_SECONDS:
		visible = false
		set_process(false)
	elif frames >= 1 and seconds >= LIT_SECONDS:
		_light(TAIL_FADE)


func _light(fade: float) -> void:
	_side.set_instance_shader_parameter(&"fade", fade)
	_face.set_instance_shader_parameter(&"fade", fade)
	visible = true


func _build() -> void:
	_ensure_meshes()
	_side = _quad(&"FlashSide", _side_mesh)
	_face = _quad(&"FlashFace", _face_mesh)


func _quad(node_name: StringName, mesh: QuadMesh) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	# The shader turns the quads round the barrel: cull on a box that holds
	# every way they can face.
	var reach := SIDE_SIZE.y * 1.6
	mi.custom_aabb = AABB(Vector3.ONE * -reach, Vector3.ONE * reach * 2.0)
	add_child(mi)
	return mi


static func _ensure_meshes() -> void:
	if _side_mesh != null:
		return
	var side_mat := ShaderMaterial.new()
	side_mat.shader = SHADER
	side_mat.set_shader_parameter(&"face_view", false)
	side_mat.set_shader_parameter(&"grid", Vector2(8.0, 16.0))
	_side_mesh = QuadMesh.new()
	_side_mesh.size = SIDE_SIZE
	# Base on the muzzle, flame out along the barrel (the shader maps the
	# quad's y onto the barrel).
	_side_mesh.center_offset = Vector3(0.0, SIDE_SIZE.y * 0.5, 0.0)
	_side_mesh.material = side_mat
	var face_mat := ShaderMaterial.new()
	face_mat.shader = SHADER
	face_mat.set_shader_parameter(&"face_view", true)
	face_mat.set_shader_parameter(&"grid", Vector2(12.0, 12.0))
	_face_mesh = QuadMesh.new()
	_face_mesh.size = Vector2(FACE_SIZE, FACE_SIZE)
	_face_mesh.material = face_mat
