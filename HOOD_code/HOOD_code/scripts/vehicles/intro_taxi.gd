class_name IntroTaxi
extends Node3D

## The cab in the new-game opening ([OpeningCinematic]): the Taxi Driver job's
## sedan with its yellow paint ([constant JobsCatalog.TAXI_SCENE] /
## [constant JobsCatalog.TAXI_PAINT]), as a picture only. No [Vehicle], no
## physics body, no sync, no save row: the model, two headlights, an engine
## loop and the kerb-side door the rider gets out of. The cinematic moves it
## along its path with [method place] and frees it once it has driven out of
## view, so nothing of it outlives the opening.

const MODEL := "res://assets/Vehicles/Sedan/Sedan.blend"
## The kerb-side door (model left / right, a 2-door body: the rider gets out
## of the front one) and how far it swings, as [Vehicle] does it.
const DOOR_LEFT := "DoorFL"
const DOOR_RIGHT := "DoorFR"
const DOOR_DEGREES := 60.0
## Seconds for the door to swing fully open or shut.
const DOOR_SECONDS := 0.45
## Where the rider stands after getting out, from the car's origin: this far
## out to the kerb side and this far back from the origin (behind the open
## door's free end, clear of its swing).
const EXIT_SIDE := 2.1
const EXIT_BACK := 0.93
## Rolling radius for the wheel spin (m).
const WHEEL_RADIUS := 0.34
const WHEELS: Array[String] = ["Wheel_FL", "Wheel_FR", "Wheel_BL", "Wheel_BR"]
## Headlights, as on the sedan scene (car-local, front = +Z).
const LIGHTS: Array[Vector3] = [Vector3(-0.656, 0.73, 2.054), Vector3(0.58, 0.73, 1.946)]

## 0 shut .. 1 open, and where it is heading.
var door_amount := 0.0
var door_target := 0.0
## +1: the rider gets out on the car's left (model +X); -1: its right.
var kerb_side := 1.0
## Metres driven ([method place]); the wheels and the engine read it.
var travelled := 0.0
var speed := 0.0

var _model: Node3D
var _door: Node3D
var _door_rest := Vector3.ZERO
var _wheels: Array[Node3D] = []
var _wheel_rest: Array[Vector3] = []
var _engine: AudioStreamPlayer3D
var _last := Vector3.INF


func _init() -> void:
	name = "IntroTaxi"


func _ready() -> void:
	var packed := load(MODEL) as PackedScene
	if packed == null:
		return
	_model = packed.instantiate() as Node3D
	_model.name = "Model"
	add_child(_model)
	_strip_physics(_model)
	# The custom-part kit stays hidden, as on a stock car ([CarMods]).
	var parts := {}
	for part: String in CarModCatalog.part_nodes(MODEL):
		parts[part] = true
	for node: Node in _model.find_children("*", "Node3D", true, false):
		if parts.has(String(node.name)):
			(node as Node3D).visible = false
	_paint(load(JobsCatalog.TAXI_PAINT) as Texture2D)
	for wheel_name: String in WHEELS:
		var wheel := _model.find_child(wheel_name, true, false) as Node3D
		if wheel != null:
			_wheels.append(wheel)
			_wheel_rest.append(wheel.rotation)
	for at: Vector3 in LIGHTS:
		var lamp := SpotLight3D.new()
		lamp.name = "Headlight"
		lamp.transform = Transform3D(Basis(Vector3(-1, 0, 0), Vector3(0, 0.901273, 0.43325174),
			Vector3(0, 0.43325174, -0.901273)), at)
		lamp.light_color = Color(0.69, 0.58, 0.333)
		lamp.light_energy = 8.756
		lamp.light_indirect_energy = 0.0
		lamp.light_specular = 0.066
		lamp.spot_range = 8.788
		lamp.spot_attenuation = 0.6
		lamp.spot_angle = 43.17
		lamp.shadow_enabled = false
		add_child(lamp)
	var loop := Sfx.stream(&"car2_engine_loop") if Sfx != null else null
	if loop != null:
		_engine = AudioStreamPlayer3D.new()
		_engine.name = "EngineLoop"
		_engine.bus = &"Sfx"
		_engine.stream = loop
		_engine.volume_db = -9.0
		_engine.unit_size = 9.0
		_engine.max_distance = 52.0
		_engine.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		add_child(_engine)


## Picks the door on [param side] (+1 left, -1 right) as the one the rider uses.
func use_side(side: float) -> void:
	kerb_side = 1.0 if side >= 0.0 else -1.0
	if _model == null:
		return
	_door = _model.find_child(DOOR_LEFT if kerb_side > 0.0 else DOOR_RIGHT, true, false) as Node3D
	if _door != null:
		_door_rest = _door.rotation


## Where the car stops so a rider getting out of the [param side] door
## (+1 left, -1 right) stands at [param spot], driving along [param heading].
static func stop_for(spot: Vector3, heading: Vector3, side: float) -> Transform3D:
	var fwd := Vector3(heading.x, 0.0, heading.z).normalized()
	var left := Vector3.UP.cross(fwd)
	var at := spot - left * (EXIT_SIDE * side) + fwd * EXIT_BACK
	return Transform3D(Basis.looking_at(-fwd, Vector3.UP), at)


## Which side of a car driving along [param heading] at [param car] the
## spot [param spot] is on: +1 left, -1 right.
static func side_of(car: Vector3, heading: Vector3, spot: Vector3) -> float:
	var left := Vector3.UP.cross(Vector3(heading.x, 0.0, heading.z).normalized())
	return 1.0 if (spot - car).dot(left) >= 0.0 else -1.0


## Where the rider stands beside this car, from its pose [param xf].
static func exit_spot(xf: Transform3D, side: float) -> Vector3:
	var fwd := Vector3(xf.basis.z.x, 0.0, xf.basis.z.z).normalized()
	var left := Vector3.UP.cross(fwd)
	return xf.origin + left * (EXIT_SIDE * side) - fwd * EXIT_BACK


## Puts the car at [param xf] (front = +Z), [param delta] seconds after the
## last pose: the wheels roll and the engine follows the speed.
func place(xf: Transform3D, delta: float) -> void:
	global_transform = xf
	if _last != Vector3.INF:
		var step := Vector2(xf.origin.x - _last.x, xf.origin.z - _last.z).length()
		var ahead := (xf.origin - _last).dot(xf.basis.z)
		travelled += step
		speed = step / delta if delta > 0.0001 else speed
		var turn := (step if ahead >= 0.0 else -step) / WHEEL_RADIUS
		for i in _wheels.size():
			var wheel := _wheels[i]
			if is_instance_valid(wheel):
				wheel.rotation.x = wrapf(wheel.rotation.x + turn, -PI, PI)
	_last = xf.origin
	_tick_engine()


## Swings the door toward [param target] (0 shut, 1 open); [method tick_door]
## moves it. Plays the door sound at the start of each swing.
func set_door(target: float) -> void:
	if is_equal_approx(target, door_target):
		return
	door_target = clampf(target, 0.0, 1.0)
	if Sfx != null and is_inside_tree():
		Sfx.play_at(&"car_door_open" if door_target > door_amount else &"car_door_close", self, -4.0)


func tick_door(delta: float) -> void:
	door_amount = move_toward(door_amount, door_target, delta / DOOR_SECONDS)
	if _door != null:
		var swing := deg_to_rad(DOOR_DEGREES) * kerb_side * door_amount
		_door.rotation = _door_rest + Vector3(0.0, 0.0, swing)


## The car's box in world space (model meshes).
func world_box() -> AABB:
	var box := AABB()
	var first := true
	if _model == null:
		return AABB(global_position - Vector3(1, 0, 2.5), Vector3(2, 1.6, 5))
	for node: Node in _model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var b := mi.global_transform * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box


func _tick_engine() -> void:
	if _engine == null or not is_inside_tree():
		return
	# Idling at the kerb, then pulling away.
	var pace := clampf(speed / 14.0, 0.0, 1.0)
	_engine.pitch_scale = lerpf(0.84, 1.3, pace)
	_engine.volume_db = lerpf(-14.0, -4.0, pace)
	if not _engine.playing:
		_engine.play()


func _paint(tex: Texture2D) -> void:
	if tex == null or _model == null:
		return
	var folder := MODEL.get_base_dir()
	for node: Node in _model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var mat := mi.get_surface_override_material(i)
			if mat == null:
				mat = mi.mesh.surface_get_material(i)
			var std := mat as StandardMaterial3D
			if std != null and std.albedo_texture != null \
					and std.albedo_texture.resource_path.get_base_dir() == folder:
				var copy := std.duplicate() as StandardMaterial3D
				copy.albedo_texture = tex
				mi.set_surface_override_material(i, copy)
				continue
			var shader := mat as ShaderMaterial
			if shader != null:
				var albedo := shader.get_shader_parameter(&"albedo_texture") as Texture2D
				if albedo != null and albedo.resource_path.get_base_dir() == folder:
					var copy := shader.duplicate() as ShaderMaterial
					copy.set_shader_parameter(&"albedo_texture", tex)
					mi.set_surface_override_material(i, copy)


## The imported collision (the chassis hull) goes: this is a picture only.
func _strip_physics(root: Node) -> void:
	for node: Node in root.find_children("*", "CollisionObject3D", true, false):
		node.get_parent().remove_child(node)
		node.free()
	for node: Node in root.find_children("*", "CollisionShape3D", true, false):
		node.get_parent().remove_child(node)
		node.free()
