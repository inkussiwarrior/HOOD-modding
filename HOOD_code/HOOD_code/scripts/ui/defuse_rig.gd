extends LockRig

## Trap bomb box for [DefuseWindow]: the casing open from the front, a charge
## taped to the back wall, a terminal strip down each side and one coloured
## wire per row running from its left terminal to the right terminal of the
## same colour (the right column is shuffled, so the wires cross). A red LED
## on the top rim blinks while it is armed.
##
## Cut phase: the detonator wire glows, the others go dark, a green sleeve sits
## on its straight left lead and a white blade sweeps along that lead. A cut
## splits the lead, the LED turns green and the rims flash. Built in metres
## like the ATM breach box ([code]atm_lock_rig.gd[/code]); posed by the window.

const METAL := preload("res://assets/UI/Locks/atm_metal.png")

const WIDTH := 0.3
const DEPTH := 0.08
const WALL := 0.008
const ROW_PITCH := 0.05
const ROW_PAD := 0.022
const STRIP_W := 0.026
const STRIP_INSET := 0.012
const TERM := 0.017
## Straight lead out of the left terminal (the cut track), and into the right.
const LEAD_L := 0.11
const LEAD_R := 0.04
const WIRE := 0.0055
const WIRE_STEP := 0.0045
const SHELL := Color(0.15, 0.16, 0.13)
const RIM := Color(0.6, 0.6, 0.58)
const STRIP := Color(0.08, 0.075, 0.07)
const CHARGE := Color(0.27, 0.28, 0.18)
const BRASS := Color(0.78, 0.62, 0.3)
const LED_RED := Color(1.0, 0.12, 0.08)
const BLINK_SECONDS := 0.9
## Blade half-width along the lead and the gap a cut leaves.
const CUT_GAP := 0.007

var _height := 0.0
var _rows := 0
var _box: Node3D
var _wires: Array[Node3D] = []
var _wire_mats: Array[StandardMaterial3D] = []
var _colors: Array[Color] = []
var _rim_mats: Array[StandardMaterial3D] = []
var _led_mat: StandardMaterial3D
var _led_time := 0.0
var _armed := true
var _cut_row := -1
var _lead_x0 := 0.0
var _lead_len := 0.0
var _zone: MeshInstance3D
var _zone_mat: StandardMaterial3D
var _blade: MeshInstance3D
var _glow_time := 0.0


func _init() -> void:
	cam_offset = Vector3(0.0, -0.012, -0.36)
	cam_tilt = Vector3(-6.0, 0.0, 0.0)
	dock_local = Vector3(0.0, -0.13, 0.0)
	fill_energy = 0.9
	fill_at = Vector3(0.0, 0.08, 0.25)


func _build() -> void:
	_box = Node3D.new()
	_box.name = "Box"
	add_child(_box)


## No spare-pick strip on a bomb.
func watch_stock(_bag: Inventory) -> void:
	super(null)


## Builds the casing, the strips and the wires. [param colors][i] is row i's
## colour on the left; [param right_rows][i] is the right-column row its wire
## lands on.
func build_puzzle(colors: Array[Color], right_rows: Array[int]) -> void:
	for child: Node in _box.get_children():
		child.queue_free()
	_wires.clear()
	_wire_mats.clear()
	_rim_mats.clear()
	_colors = colors.duplicate()
	_rows = colors.size()
	_cut_row = -1
	_armed = true
	_zone = null
	_blade = null
	_height = float(_rows) * ROW_PITCH + ROW_PAD * 2.0 + WALL * 2.0
	var h := _height
	var shell := wear(_paint(SHELL, 0.65), METAL)
	var back := wear(_paint(Color(0.08, 0.085, 0.08), 0.85), METAL)
	_add_box(_box, "Back", Vector3(WIDTH, h, WALL), back, Vector3(0, 0, -DEPTH * 0.5 + WALL * 0.5))
	_add_box(_box, "Top", Vector3(WIDTH, WALL, DEPTH), shell, Vector3(0, h * 0.5 - WALL * 0.5, 0))
	_add_box(_box, "Bottom", Vector3(WIDTH, WALL, DEPTH), shell, Vector3(0, -h * 0.5 + WALL * 0.5, 0))
	_add_box(_box, "Left", Vector3(WALL, h, DEPTH), shell, Vector3(-WIDTH * 0.5 + WALL * 0.5, 0, 0))
	_add_box(_box, "Right", Vector3(WALL, h, DEPTH), shell, Vector3(WIDTH * 0.5 - WALL * 0.5, 0, 0))
	var z := DEPTH * 0.5 + 0.0008
	for rim: Array in [
			["RimTop", Vector3(WIDTH, WALL, 0.0016), Vector3(0, h * 0.5 - WALL * 0.5, z)],
			["RimBottom", Vector3(WIDTH, WALL, 0.0016), Vector3(0, -h * 0.5 + WALL * 0.5, z)],
			["RimLeft", Vector3(WALL, h, 0.0016), Vector3(-WIDTH * 0.5 + WALL * 0.5, 0, z)],
			["RimRight", Vector3(WALL, h, 0.0016), Vector3(WIDTH * 0.5 - WALL * 0.5, 0, z)]]:
		var mat := _glow(RIM, 0.35)
		mat.metallic = 0.8
		wear(mat, METAL)
		_rim_mats.append(mat)
		_add_box(_box, String(rim[0]), rim[1] as Vector3, mat, rim[2] as Vector3)
	# The charge: an olive slab taped to the back wall between the strips.
	var back_z := -DEPTH * 0.5 + WALL
	var charge := _paint(CHARGE, 0.9)
	_add_box(_box, "Charge", Vector3(0.09, h - WALL * 2.0 - 0.03, 0.02), charge,
		Vector3(0.0, 0.0, back_z + 0.01))
	var tape := _paint(Color(0.05, 0.05, 0.05), 0.6)
	for k in 2:
		_add_box(_box, "Tape%d" % k, Vector3(0.096, 0.012, 0.022), tape,
			Vector3(0.0, (h - WALL * 2.0) * (0.22 if k == 0 else -0.22), back_z + 0.01))
	# LED on the top rim, front.
	_led_mat = _glow(LED_RED, 2.2)
	_add_box(_box, "Led", Vector3(0.02, 0.008, 0.014), _led_mat,
		Vector3(WIDTH * 0.36, h * 0.5 + 0.003, DEPTH * 0.5 - 0.012))
	# Terminal strips.
	var strip := _paint(STRIP, 0.5)
	var strip_z := back_z + 0.004
	var xl := _strip_x(true)
	var xr := _strip_x(false)
	for side: Array in [["StripL", xl], ["StripR", xr]]:
		_add_box(_box, String(side[0]), Vector3(STRIP_W, h - WALL * 2.0 - 0.01, 0.008), strip,
			Vector3(float(side[1]), 0.0, strip_z))
	var term_z := strip_z + 0.004 + TERM * 0.5
	for i in _rows:
		var col := colors[i]
		var r := right_rows[i] if i < right_rows.size() else i
		for at: Vector2 in [Vector2(xl, _row_y(i)), Vector2(xr, _row_y(r))]:
			var cap := _glow(col, 0.5)
			_add_box(_box, "Term%d_%d" % [i, int(at.x > 0.0)], Vector3(TERM, TERM, TERM), cap,
				Vector3(at.x, at.y, term_z))
			_add_cyl(_box, "Screw%d_%d" % [i, int(at.x > 0.0)], TERM * 0.28, 0.003, _metal(BRASS, 0.4),
				Vector3(at.x, at.y, term_z + TERM * 0.5 + 0.0015), Vector3(90, 0, 0), 10)
		_build_wire(i, _row_y(i), _row_y(r), _wire_z(i))
	_lead_x0 = xl + TERM * 0.5 + 0.004
	_lead_len = LEAD_L - 0.008
	dock_local = Vector3(0.0, -h * 0.5 - 0.01, DEPTH * 0.5)


func _build_wire(i: int, y0: float, y1: float, z: float) -> void:
	var wire := Node3D.new()
	wire.name = "Wire%d" % i
	_box.add_child(wire)
	var mat := _glow(_colors[i], 0.45)
	mat.roughness = 0.35
	var xl := _strip_x(true) + TERM * 0.5
	var xr := _strip_x(false) - TERM * 0.5
	var a := Vector3(xl, y0, z)
	var b := Vector3(xl + LEAD_L, y0, z)
	var c := Vector3(xr - LEAD_R, y1, z)
	var d := Vector3(xr, y1, z)
	_segment(wire, "Lead", a, b, mat)
	_segment(wire, "Cross", b, c, mat)
	_segment(wire, "Tail", c, d, mat)
	_wires.append(wire)
	_wire_mats.append(mat)


func _segment(parent: Node3D, node_name: String, from: Vector3, to: Vector3, mat: Material) -> MeshInstance3D:
	var d := to - from
	var length := Vector2(d.x, d.y).length()
	var angle := rad_to_deg(atan2(d.y, d.x))
	# A touch longer so joints overlap instead of leaving a notch.
	return _add_box(parent, node_name, Vector3(length + WIRE, WIRE, WIRE), mat,
		(from + to) * 0.5, Vector3(0, 0, angle))


## Global point on the box's front-left edge at row [param i] (the window
## hangs that row's CHECK button just left of it).
func row_anchor(i: int) -> Vector3:
	return to_global(Vector3(-WIDTH * 0.5, _row_y(clampi(i, 0, maxi(_rows - 1, 0))), DEPTH * 0.5))


## Global point on row [param i]'s left terminal (its height on screen).
func row_point(i: int) -> Vector3:
	return to_global(Vector3(_strip_x(true), _row_y(clampi(i, 0, maxi(_rows - 1, 0))), _wire_z(i)))


## Global centre of the box's front (the CHECK card sits over it).
func face_center() -> Vector3:
	return to_global(Vector3(0.0, 0.0, DEPTH * 0.5))


## A checked safe wire goes dark, so the rest read.
func mark_safe(i: int) -> void:
	if i < 0 or i >= _wire_mats.size():
		return
	set_glow(_wire_mats[i], _colors[i].darkened(0.3), 0.04)


## The detonator: it glows, the others go dark, and the cut track appears on
## its left lead (green sleeve from [param zone_start], [param zone_width] of
## the lead).
func arm_cut(i: int, zone_start: float, zone_width: float) -> void:
	_cut_row = i
	for k in _wire_mats.size():
		if k != i:
			set_glow(_wire_mats[k], _colors[k].darkened(0.5), 0.02)
	var z := _wire_z(i)
	if _zone == null:
		_zone_mat = _glow(UITheme.GOOD, 0.7)
		_zone = _add_box(_box, "Zone", Vector3(1, WIRE * 3.2, WIRE * 3.2), _zone_mat, Vector3.ZERO)
		_blade = _add_box(_box, "Blade", Vector3(0.003, 0.032, 0.003), _glow(Color.WHITE, 1.8), Vector3.ZERO)
	set_zone(zone_start, zone_width)
	_zone.position.y = _row_y(i)
	_zone.position.z = z
	_blade.position = Vector3(_lead_x0, _row_y(i), z + WIRE * 2.0)
	_zone.visible = true
	_blade.visible = true
	var s := _zone.scale
	_zone.scale = Vector3(s.x, 0.2, 0.2)
	create_tween().tween_property(_zone, ^"scale", Vector3(s.x, 1, 1), 0.22) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Moves the green sleeve (after a miss).
func set_zone(zone_start: float, zone_width: float) -> void:
	if _zone == null:
		return
	_zone.scale.x = zone_width * _lead_len
	_zone.position.x = _lead_x0 + (zone_start + zone_width * 0.5) * _lead_len


## Blade at [param t] (0..1 along the lead), shaking by [param shake] after a miss.
func set_tick(t: float, shake: float) -> void:
	if _blade == null or _cut_row < 0:
		return
	var wobble := sin(Time.get_ticks_msec() * 0.08) * shake * 0.003
	_blade.position.x = _lead_x0 + clampf(t, 0.0, 1.0) * _lead_len + wobble


## Snips the lead at [param t]: it splits, the ends spring apart, the LED goes
## green and steady.
func cut(t: float) -> void:
	if _cut_row < 0 or _cut_row >= _wires.size():
		return
	_armed = false
	set_glow(_led_mat, UITheme.GOOD, 2.0)
	var wire := _wires[_cut_row]
	var lead := wire.get_node_or_null(^"Lead") as Node3D
	if lead != null:
		lead.visible = false
	var y := _row_y(_cut_row)
	var z := _wire_z(_cut_row)
	var x_cut := _lead_x0 + clampf(t, 0.0, 1.0) * _lead_len
	var x0 := _strip_x(true) + TERM * 0.5
	var x1 := x0 + LEAD_L
	var mat := _wire_mats[_cut_row]
	set_glow(mat, _colors[_cut_row], 0.6)
	var left := _segment(wire, "LeadA", Vector3(x0, y, z), Vector3(x_cut - CUT_GAP, y, z), mat)
	var right := _segment(wire, "LeadB", Vector3(x_cut + CUT_GAP, y, z), Vector3(x1, y, z), mat)
	for piece: Array in [[left, 1.0], [right, -1.0]]:
		var node := piece[0] as Node3D
		var side := float(piece[1])
		var t2 := create_tween().set_parallel(true)
		t2.tween_property(node, ^"position:x", node.position.x - side * 0.004, 0.25) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		t2.tween_property(node, ^"rotation_degrees:z", side * -7.0, 0.3) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if _zone != null:
		_zone.visible = false
	if _blade != null:
		_blade.visible = false


## Rims glow: [param amount] 0..1 of [param color] (hit / miss flash).
func set_flash(color: Color, amount: float) -> void:
	var a := clampf(amount, 0.0, 1.0)
	for mat: StandardMaterial3D in _rim_mats:
		mat.emission = RIM.lerp(color, a)
		mat.emission_energy_multiplier = lerpf(0.35, 2.4, a)


func _process(delta: float) -> void:
	super(delta)
	if not visible or _led_mat == null:
		return
	if _armed:
		_led_time = fmod(_led_time + delta, BLINK_SECONDS)
		var on := _led_time < BLINK_SECONDS * 0.18
		_led_mat.emission_energy_multiplier = 3.2 if on else 0.15
	if _cut_row >= 0 and _armed:
		_glow_time += delta
		var pulse := 0.5 + 0.5 * sin(_glow_time * 6.0)
		set_glow(_wire_mats[_cut_row], _colors[_cut_row].lerp(Color.WHITE, 0.1 * pulse), lerpf(0.7, 1.6, pulse))


func _strip_x(left: bool) -> float:
	var x := WIDTH * 0.5 - WALL - STRIP_INSET - STRIP_W * 0.5
	return -x if left else x


func _row_y(i: int) -> float:
	return _height * 0.5 - WALL - ROW_PAD - ROW_PITCH * (float(i) + 0.5)


func _wire_z(i: int) -> float:
	var back_z := -DEPTH * 0.5 + WALL
	return back_z + 0.008 + TERM * 0.5 + 0.002 + float(i) * WIRE_STEP
