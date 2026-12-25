extends LockRig

## Car lock wheel: a free-standing steel dial, leaning back a little. The
## dial's groove carries the green zones and spins under a fixed needle at
## the top; a set zone goes white and sinks into the groove. Three lamps
## under the dial light red, one per strike. The bezel flashes green on a
## set and red on a slip. Posed by [CarLockpickWindow].

const DIAL_R := 0.082
const GROOVE_IN := 0.054
const GROOVE_OUT := 0.076
const FACE_Z := 0.004
const ZONE_DEPTH := 0.004
const SINK := -0.002
const LAMP_GAP := 0.022

var _wheel: Node3D
var _zones: Array[MeshInstance3D] = []
var _zone_mats: Array[StandardMaterial3D] = []
var _lamp_mats: Array[StandardMaterial3D] = []
var _bezel_mat: StandardMaterial3D


func _init() -> void:
	cam_offset = Vector3(0.0, -0.012, -0.34)
	cam_tilt = Vector3(-12.0, 8.0, 0.0)
	dock_local = Vector3(0.0, -0.125, 0.0)
	stock_local = Vector3(-0.245, 0.03, -0.008)
	fill_energy = 0.8
	fill_at = Vector3(0.07, 0.12, 0.22)


func _build() -> void:
	var bezel := MeshInstance3D.new()
	bezel.name = "Bezel"
	var torus := TorusMesh.new()
	torus.inner_radius = DIAL_R + 0.001
	torus.outer_radius = DIAL_R + 0.008
	torus.rings = 48
	torus.ring_segments = 8
	bezel.mesh = torus
	_bezel_mat = _metal(Color(0.5, 0.5, 0.52), 0.3)
	bezel.material_override = _bezel_mat
	bezel.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	_finish_mesh(bezel)
	add_child(bezel)
	_wheel = Node3D.new()
	_wheel.name = "Wheel"
	add_child(_wheel)
	_add_cyl(_wheel, "Disk", DIAL_R, 0.012, _metal(Color(0.2, 0.2, 0.21), 0.45),
		Vector3(0.0, 0.0, FACE_Z - 0.006), Vector3(90.0, 0.0, 0.0), 40)
	var groove := MeshInstance3D.new()
	groove.name = "Groove"
	groove.mesh = arc_mesh(GROOVE_IN - 0.002, GROOVE_OUT + 0.002, 0.0, TAU, 0.0015)
	groove.material_override = _paint(Color(0.04, 0.04, 0.045), 0.9)
	groove.position.z = FACE_Z
	_finish_mesh(groove)
	_wheel.add_child(groove)
	var tick_mat := _metal(Color(0.62, 0.62, 0.6), 0.4)
	for k in 24:
		var a := TAU * float(k) / 24.0
		var r := GROOVE_IN - 0.009
		_add_box(_wheel, "Tick%d" % k, Vector3(0.0022, 0.008, 0.002), tick_mat,
			Vector3(cos(a) * r, sin(a) * r, FACE_Z + 0.001), Vector3(0.0, 0.0, rad_to_deg(a) - 90.0))
	_add_cyl(_wheel, "Hub", 0.02, 0.01, _metal(Color(0.36, 0.36, 0.37), 0.35),
		Vector3(0.0, 0.0, FACE_Z + 0.004), Vector3(90.0, 0.0, 0.0))
	_add_box(_wheel, "Keyhole", Vector3(0.004, 0.016, 0.004), _paint(Color(0.02, 0.02, 0.02), 0.9),
		Vector3(0.0, 0.0, FACE_Z + 0.008))
	# Fixed needle at the top, apex down over the groove.
	var needle := MeshInstance3D.new()
	needle.name = "Needle"
	var prism := PrismMesh.new()
	prism.size = Vector3(0.018, 0.024, 0.008)
	needle.mesh = prism
	needle.material_override = _glow(Color(0.95, 0.95, 0.92), 0.35)
	needle.rotation_degrees = Vector3(0.0, 0.0, 180.0)
	needle.position = Vector3(0.0, GROOVE_OUT + 0.012, FACE_Z + 0.008)
	_finish_mesh(needle)
	add_child(needle)
	_add_box(self, "NeedleMount", Vector3(0.026, 0.01, 0.012), _metal(Color(0.3, 0.3, 0.31), 0.4),
		Vector3(0.0, GROOVE_OUT + 0.027, FACE_Z + 0.002))
	for s in CarLockpickWindow.MAX_STRIKES:
		var mat := _glow(Color(0.22, 0.04, 0.04), 0.15)
		_lamp_mats.append(mat)
		var x := (float(s) - float(CarLockpickWindow.MAX_STRIKES - 1) * 0.5) * LAMP_GAP
		_add_cyl(self, "Lamp%d" % s, 0.0065, 0.006, mat, Vector3(x, -DIAL_R - 0.022, -0.004),
			Vector3(90.0, 0.0, 0.0), 12)


## New zones on the groove: centre angles and widths in the window's ring
## space (screen angles, y down, so they are mirrored into the dial).
func set_zones(centres: Array[float], widths: Array[float]) -> void:
	for zone: MeshInstance3D in _zones:
		zone.queue_free()
	_zones.clear()
	_zone_mats.clear()
	for i in centres.size():
		var mid := -centres[i]
		var half := widths[i] * 0.5
		var zone := MeshInstance3D.new()
		zone.name = "Zone%d" % i
		zone.mesh = arc_mesh(GROOVE_IN, GROOVE_OUT, mid - half, mid + half, ZONE_DEPTH)
		var mat := _glow(UITheme.GOOD, 0.6)
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		zone.material_override = mat
		zone.position.z = FACE_Z
		_finish_mesh(zone)
		_wheel.add_child(zone)
		_zones.append(zone)
		_zone_mats.append(mat)


## Zone [param index] set: it goes white and sinks into the groove.
func mark_set(index: int) -> void:
	if index < 0 or index >= _zones.size():
		return
	set_glow(_zone_mats[index], Color(1.0, 1.0, 0.97), 1.6)
	var zone := _zones[index]
	zone.position.z = FACE_Z + 0.004
	zone.create_tween().tween_property(zone, ^"position:z", FACE_Z + SINK, 0.16) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	var t := create_tween()
	t.tween_method(func(g: float) -> void: set_glow(_zone_mats[index], Color(1.0, 1.0, 0.97), g),
		3.2, 0.9, 0.35)


## The window's ring spin (screen-space radians).
func set_spin(spin: float, shake: float) -> void:
	_wheel.rotation.z = -spin
	_wheel.position.x = sin(Time.get_ticks_msec() * 0.07) * shake * 0.0025


func set_strikes(count: int) -> void:
	for s in _lamp_mats.size():
		if s < count:
			set_glow(_lamp_mats[s], UITheme.ERROR, 1.5)
		else:
			set_glow(_lamp_mats[s], Color(0.22, 0.04, 0.04), 0.15)


## Bezel glow: [param amount] 0..1 of [param color].
func set_flash(color: Color, amount: float) -> void:
	if _bezel_mat == null:
		return
	var a := clampf(amount, 0.0, 1.0)
	_bezel_mat.emission = Color(0.5, 0.5, 0.52).lerp(color, a)
	_bezel_mat.emission_energy_multiplier = lerpf(0.22, 2.4, a)
