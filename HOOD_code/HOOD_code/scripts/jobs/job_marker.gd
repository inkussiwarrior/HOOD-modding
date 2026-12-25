class_name JobMarker
extends Node3D

## A jobs.n3t pickup or drop spot: a light column, a ring on the ground and a
## bobbing parcel. E hands goods over through [Jobs]. Built by [Jobs] on the
## worker's machine only (each client receives just its own job).

const COLUMN_HEIGHT := 3.2
const RING_RADIUS := 0.85

var job_uid := 0
var step_index := 0
var _kind := &"drop"
var _label := ""
var _color := Color(0.96, 0.82, 0.18)
var _parcel: Node3D
var _t := 0.0


func setup(uid: int, step: int, kind: StringName, label: String, color: Color) -> void:
	job_uid = uid
	step_index = step
	_kind = kind
	_label = label
	_color = color


func _ready() -> void:
	build_beacon(self, _color)
	_build_parcel()
	var interact := Interactable.new()
	interact.name = "Interactable"
	interact.display_name = _label
	interact.verb = "Pick up" if _kind == &"pickup" else "Hand over"
	interact.max_distance = 3.0
	interact.punch_on_interact = false
	interact.sound_on_interact = &"pickup"
	interact.prompt_provider = _prompt
	interact.visual_root_path = ^"../Parcel"
	var col := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = RING_RADIUS + 0.2
	shape.height = 2.2
	col.shape = shape
	col.position.y = 1.1
	interact.add_child(col)
	add_child(interact)
	interact.interacted.connect(_on_interacted)


func _process(delta: float) -> void:
	_t += delta
	if _parcel != null:
		_parcel.position.y = 1.15 + sin(_t * 2.2) * 0.08
		_parcel.rotation.y = _t * 1.4


func _prompt(player: Node) -> String:
	return Jobs.marker_prompt(job_uid, step_index, player as Player)


func _on_interacted(player: Node) -> void:
	Jobs.server_use_marker(job_uid, step_index, player as Player)


## E on this machine ([method Interactable.activate_local]). Only the worker's
## machine has this marker, so on a client the host could not find it by path:
## the hand-in goes to the host through [method Jobs.request_use_marker].
func activate_local(_player: Node) -> void:
	Jobs.request_use_marker(job_uid, step_index)


## The drop-spot look on its own: a glowing ring on the ground and a faint
## see-through column over it, both in [param color]. Added under
## [param parent] at its origin. Other "bring it here" guides reuse it (the
## shop pay spot, [PayGuide]).
static func build_beacon(parent: Node3D, color: Color, radius: float = RING_RADIUS,
		height: float = COLUMN_HEIGHT) -> void:
	var ring := MeshInstance3D.new()
	ring.name = "Ring"
	var torus := TorusMesh.new()
	torus.inner_radius = radius - 0.08
	torus.outer_radius = radius
	torus.rings = 32
	torus.ring_segments = 6
	torus.material = _glow(color, 0.9, 1.6)
	ring.mesh = torus
	ring.position.y = 0.04
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(ring)
	var column := MeshInstance3D.new()
	column.name = "Column"
	var tube := CylinderMesh.new()
	tube.top_radius = radius * 0.92
	tube.bottom_radius = radius * 0.92
	tube.height = height
	tube.cap_top = false
	tube.cap_bottom = false
	tube.radial_segments = 24
	tube.material = _glow(color, 0.12, 0.6)
	column.mesh = tube
	column.position.y = height * 0.5
	column.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(column)


static func _glow(color: Color, alpha: float, energy: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(color.r, color.g, color.b, alpha)
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = energy
	return mat



func _build_parcel() -> void:
	_parcel = Node3D.new()
	_parcel.name = "Parcel"
	add_child(_parcel)
	var box := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.42, 0.28, 0.34)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.62, 0.45, 0.27)
	mat.roughness = 0.9
	mesh.material = mat
	box.mesh = mesh
	_parcel.add_child(box)
	var tape := MeshInstance3D.new()
	var strip := BoxMesh.new()
	strip.size = Vector3(0.35, 0.245, 0.06)
	var tape_mat := StandardMaterial3D.new()
	tape_mat.albedo_color = Color(0.86, 0.8, 0.62)
	strip.material = tape_mat
	tape.mesh = strip
	_parcel.add_child(tape)
