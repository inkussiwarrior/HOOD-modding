extends LockRig

## Door pin lock: the cylinder with the awl and screwdriver seated in the
## keyhole. Tips sit in the hole; handles come back toward the lens on a
## slight tilt. The spare picks stand on a strip to the lower left.

const AWL_SCENE := preload("res://assets/items/Awl.glb")
const DRIVER_SCENE := preload("res://assets/items/Screwdriver.glb")
const AWL_ALBEDO := preload("res://assets/items/Awl_awl.jpg")
const DRIVER_ALBEDO := preload("res://assets/items/Screwdriver_ScrewDriverPlasticTexture.jpg")

const LOCK_RADIUS := 0.034
## Tool length (rig metres) and handle lean off the keyhole axis, sized so
## the handles stop well short of the lens and stay on screen all the way
## round (the awl rolls, the screwdriver turns with the lock and rides the
## rig's downward tilt) at the widest FOV. At 0.22 / 0.28 long they crossed
## the near plane from FOV 75 up (cut flat, hollow inside) and swept off the
## frame (smoke _test_lock_rig_frame).
const AWL_LENGTH := 0.16
const DRIVER_LENGTH := 0.15
const AWL_TILT := Vector3(-26.0, 24.0, 0.0)
const DRIVER_TILT := Vector3(14.0, -12.0, 0.0)
const HOLE_INSET := -0.012

## New-hand hints on the lock face ([method set_hints]), in rig space so they
## do not turn with the cylinder: a glow round the keyway, a ghost ring the
## awl rolls along with a lit notch (and two chevrons) where it sits now, and
## a clockwise arrow down the right for the turn. Unlit and additive, so a
## fade is only a darker colour; the whole set hides at zero.
const HINT_TINT := Color(0.95, 0.93, 0.86)
const HINT_Z := 0.011
const KEYWAY_RING := Vector2(0.0108, 0.0128)
const ROLL_RING := Vector2(0.039, 0.0412)
const NOTCH_RING := Vector2(0.0375, 0.0428)
const NOTCH_HALF := 0.13
const TURN_RING := Vector2(0.047, 0.0505)
## Turn arrow, radians counter-clockwise from +X; it runs clockwise.
const TURN_FROM := 1.15
const TURN_TO := -0.4
## Where the turn key's keycap sits (rig space, beside the arrow's middle).
const TURN_KEY_AT := Vector3(0.064, 0.012, HINT_Z)
## Brightness of each part at full hint.
const HINT_GLOW := {&"keyway": 0.55, &"ring": 0.38, &"notch": 1.0, &"turn": 0.8,
	&"sweet": 1.0, &"halo": 0.3}
## The sweet spot as a green band on the roll ring ([method set_sweet]),
## drawn at [constant SWEET_DRAWN] of its judged width so an awl that looks
## inside it is inside it, with a faint wider halo. Once the awl sits in it
## ([method set_hints] [code]ready[/code]) the notch, the turn arrow and the
## pinned turn key go green too: turn now.
const SWEET_TINT := UITheme.GOOD
const SWEET_RING := Vector2(0.0368, 0.0442)
const HALO_RING := Vector2(0.034, 0.047)
const SWEET_DRAWN := 0.9
## The halo's extra reach past each end of the band, radians.
const HALO_OVER := 0.06
## Brightness of the band with the awl far off, and in the spot (pulsing).
const SWEET_FAR := 0.72
const SWEET_ON := 1.25

## Angle the awl's handle leans toward in its own frame, before any roll
## (from [constant AWL_TILT]).
var _awl_lean := 0.0
var _hint_mats := {}
## Half-width (radians on the ring) the sweet band was last built at.
var _sweet_built := -1.0


func _init() -> void:
	cam_offset = Vector3(0.03, -0.05, -0.36)
	cam_tilt = Vector3(12.0, 0.0, 0.0)
	dock_local = Vector3(0.0, -0.05, 0.0)
	stock_local = Vector3(-0.17, -0.035, -0.01)


func _build() -> void:
	_build_lock()
	_build_pick()
	_build_driver()
	_build_hints()


## [param roll] lights the keyway, the ring, the sweet band and the notch at
## [param pick_angle]; [param turn] the clockwise arrow. [param ready] (the
## awl in the sweet spot) turns the notch and the arrow green and pulses the
## arrow; [param near] (0 far .. 1 at the spot) brightens the band. 0..1 each.
func set_hints(roll: float, turn: float, pick_angle: float, ready: float = 0.0,
		near: float = 0.0) -> void:
	var hints := get_node_or_null(^"Hints") as Node3D
	if hints == null:
		return
	hints.visible = roll > 0.004 or turn > 0.004
	if not hints.visible:
		return
	var wave := sin(Time.get_ticks_msec() * 0.006)
	var pulse := 0.8 + 0.2 * wave
	var go := HINT_TINT.lerp(SWEET_TINT, ready)
	_hint_tint(&"keyway", roll * pulse)
	_hint_tint(&"ring", roll)
	_hint_tint(&"notch", roll * pulse, go)
	_hint_tint(&"turn", turn * (1.0 + ready * (0.35 + 0.25 * wave)), go)
	var band := lerpf(SWEET_FAR, SWEET_ON, maxf(near * 0.5, ready))
	_hint_tint(&"sweet", roll * band * lerpf(1.0, 0.9 + 0.1 * wave, ready), SWEET_TINT)
	_hint_tint(&"halo", roll * band, SWEET_TINT)
	var notch := hints.get_node_or_null(^"Notch") as Node3D
	if notch != null:
		notch.rotation.z = ring_angle(pick_angle, (ROLL_RING.x + ROLL_RING.y) * 0.5)


## Lays the green sweet band over screen angles [param angle] +- [param half]
## (y down, round the keyhole as drawn: what the game judges), shrunk to
## [constant SWEET_DRAWN]. The lock face leans away from the lens, so equal
## screen angles are not equal angles on the ring: both ends are mapped
## ([method ring_angle]) and the band is rebuilt only when its ring width
## moves.
func set_sweet(angle: float, half: float) -> void:
	var sweet := get_node_or_null(^"Hints/Sweet") as Node3D
	if sweet == null:
		return
	var mid := (SWEET_RING.x + SWEET_RING.y) * 0.5
	var drawn := half * SWEET_DRAWN
	var a0 := ring_angle(angle + drawn, mid)
	var span := angle_difference(a0, ring_angle(angle - drawn, mid))
	var over := angle_difference(ring_angle(angle + drawn + HALO_OVER, mid), a0)
	sweet.rotation.z = a0 + span * 0.5
	var width := absf(span) * 0.5
	if absf(width - _sweet_built) < 0.008:
		return
	_sweet_built = width
	(sweet.get_node(^"Band") as MeshInstance3D).mesh = arc_mesh(SWEET_RING.x, SWEET_RING.y, -width, width, 0.0006)
	var halo := width + absf(over)
	(sweet.get_node(^"Halo") as MeshInstance3D).mesh = arc_mesh(HALO_RING.x, HALO_RING.y, -halo, halo, 0.0003)


## Angle on the hint ring (rig space, counter-clockwise from +X) of the point
## of the ring of [param radius] drawn at screen angle [param screen] (y down)
## from the keyhole. That point lies on the plane through the lens, the
## keyhole and the camera's own screen direction; a straight
## [code]-screen[/code] was up to 10 degrees off at the lock's sides.
func ring_angle(screen: float, radius: float) -> float:
	if camera() == null:
		return -screen
	var inv := transform.affine_inverse()
	var eye := inv * Vector3.ZERO
	var hole := Vector3(0.0, 0.0, HOLE_INSET)
	var dir := inv.basis * Vector3(cos(screen), -sin(screen), 0.0)
	var n := (hole - eye).cross(dir)
	var a := n.x * radius
	var b := n.y * radius
	var reach := sqrt(a * a + b * b)
	if reach < 0.0000001:
		return -screen
	var base := atan2(b, a)
	var spread := acos(clampf(-n.z * (HINT_Z - HOLE_INSET) / reach, -1.0, 1.0))
	var best := -screen
	var best_dot := -INF
	for t: float in [base + spread, base - spread]:
		var side := (Vector3(cos(t) * radius, sin(t) * radius, HINT_Z) - hole).dot(dir)
		if side > best_dot:
			best_dot = side
			best = t
	return best


## Rig-space points at the two ends of the drawn sweet band (its middle
## radius), for tests.
func sweet_ends() -> PackedVector3Array:
	var sweet := get_node_or_null(^"Hints/Sweet") as Node3D
	if sweet == null:
		return PackedVector3Array()
	var mid := (SWEET_RING.x + SWEET_RING.y) * 0.5
	var out := PackedVector3Array()
	for a: float in [-_sweet_built, _sweet_built]:
		out.append(sweet.transform * Vector3(cos(a) * mid, sin(a) * mid, 0.0) + Vector3(0.0, 0.0, HINT_Z))
	return out


## Rig-space point the turn key's keycap is pinned on.
func turn_key_point() -> Vector3:
	return TURN_KEY_AT


## Where the keyhole (the awl's tip) is drawn, in a [param box] sized view.
## The door game aims the awl round this point.
func hole_on_screen(box: Vector2) -> Vector2:
	var placed := WorldWaypointLayer.project(camera(), to_global(Vector3(0.0, 0.0, HOLE_INSET)), box, 0.0)
	return placed.get("point", box * 0.5) as Vector2


func set_lock_angle(radians: float) -> void:
	var body := get_node_or_null(^"LockAxis/Lock") as Node3D
	if body != null:
		body.rotation.y = -radians


## Points the awl's handle, as drawn, at screen angle [param radians] (y down)
## from the keyhole. It rolls round the line from the keyhole to the lens
## ([method _eye_frame]), so on screen it is a clock hand of one length.
func set_pick_angle(radians: float, shake: float = 0.0) -> void:
	var pick := get_node_or_null(^"Pick") as Node3D
	if pick == null:
		return
	var wobble := sin(Time.get_ticks_msec() * 0.062) * shake * 0.14
	pick.basis = _eye_frame() * Basis(Vector3.BACK, -radians - _awl_lean + wobble)
	pick.position.z = HOLE_INSET + sin(Time.get_ticks_msec() * 0.09) * shake * 0.002


## Rig-space frame for the awl: +Z runs from the keyhole to the lens, +X is
## the camera's right. Rolled round the lock's own axis instead, the handle
## (it leans 24 degrees) swung almost end-on to the lens at the top left,
## where the lock face tilts away, and its drawn angle raced up to 6x the
## roll there. Identity off the camera.
func _eye_frame() -> Basis:
	if camera() == null:
		return Basis.IDENTITY
	var inv := transform.affine_inverse()
	var eye := (inv * Vector3.ZERO - Vector3(0.0, 0.0, HOLE_INSET)).normalized()
	var right := inv.basis * Vector3.RIGHT
	right = (right - eye * right.dot(eye)).normalized()
	return Basis(right, eye.cross(right), eye)


func set_bind_flash(amount: float) -> void:
	var well := get_node_or_null(^"LockAxis/Lock/Well") as MeshInstance3D
	if well == null:
		return
	var mat := well.material_override as StandardMaterial3D
	if mat == null:
		return
	var heat := clampf(amount, 0.0, 1.0)
	mat.albedo_color = Color(0.05, 0.04, 0.04).lerp(Color(0.46, 0.09, 0.07), heat)


func _build_lock() -> void:
	var axis := Node3D.new()
	axis.name = "LockAxis"
	# Default cylinder is Y-up. Pitch it so the face looks at the camera (+Z).
	axis.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	add_child(axis)
	var lock := Node3D.new()
	lock.name = "Lock"
	axis.add_child(lock)
	_add_cyl(lock, "Body", LOCK_RADIUS, 0.028,
		_metal(Color(0.22, 0.22, 0.23), 0.5), Vector3(0.0, -0.006, 0.0), Vector3.ZERO)
	_add_cyl(lock, "Rim", 0.03, 0.006,
		_metal(Color(0.3, 0.3, 0.31), 0.4), Vector3(0.0, 0.01, 0.0), Vector3.ZERO)
	var well_mat := _metal(Color(0.05, 0.04, 0.04), 0.82)
	_add_cyl(lock, "Well", 0.01, 0.01, well_mat, Vector3(0.0, 0.012, 0.0), Vector3.ZERO)
	_add_box(lock, "Keyhole", Vector3(0.004, 0.012, 0.016), _metal(Color(0.03, 0.03, 0.03), 0.9),
		Vector3(0.0, 0.014, 0.0))


func _build_pick() -> void:
	var lean := Basis.from_euler(AWL_TILT * (PI / 180.0)) * Vector3.BACK
	_awl_lean = atan2(lean.y, lean.x)
	var pick := Node3D.new()
	pick.name = "Pick"
	pick.position.z = HOLE_INSET
	add_child(pick)
	_mount_tool(pick, AWL_SCENE, AWL_LENGTH, AWL_ALBEDO, AWL_TILT)


func _build_driver() -> void:
	var lock := get_node(^"LockAxis/Lock") as Node3D
	var driver := Node3D.new()
	driver.name = "Driver"
	driver.position.y = HOLE_INSET
	lock.add_child(driver)
	# LockAxis already pitched the cylinder. Undo that so the driver still
	# points at the camera, then apply the handle tilt.
	driver.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	_mount_tool(driver, DRIVER_SCENE, DRIVER_LENGTH, DRIVER_ALBEDO, DRIVER_TILT)


func _build_hints() -> void:
	var hints := Node3D.new()
	hints.name = "Hints"
	hints.position.z = HINT_Z
	hints.visible = false
	add_child(hints)
	_hint_mesh(hints, "Keyway", arc_mesh(KEYWAY_RING.x, KEYWAY_RING.y, 0.0, TAU, 0.0005), &"keyway") \
		.position.z = 0.0025
	_hint_mesh(hints, "Ring", arc_mesh(ROLL_RING.x, ROLL_RING.y, 0.0, TAU, 0.0005), &"ring")
	var sweet := Node3D.new()
	sweet.name = "Sweet"
	hints.add_child(sweet)
	_hint_mesh(sweet, "Halo", null, &"halo")
	_hint_mesh(sweet, "Band", null, &"sweet")
	set_sweet(0.0, deg_to_rad(30.0))
	var notch := Node3D.new()
	notch.name = "Notch"
	hints.add_child(notch)
	_hint_mesh(notch, "Mark", arc_mesh(NOTCH_RING.x, NOTCH_RING.y, -NOTCH_HALF, NOTCH_HALF, 0.0008), &"notch")
	var mid := (ROLL_RING.x + ROLL_RING.y) * 0.5
	var chevrons := SurfaceTool.new()
	chevrons.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side: float in [-1.0, 1.0]:
		_arrow_head(chevrons, mid, side * (NOTCH_HALF + 0.11), side, 0.0042)
	_hint_mesh(notch, "Chevrons", chevrons.commit(), &"notch")
	var turn := Node3D.new()
	turn.name = "Turn"
	hints.add_child(turn)
	_hint_mesh(turn, "Arc", arc_mesh(TURN_RING.x, TURN_RING.y, TURN_TO + 0.06, TURN_FROM, 0.0005), &"turn")
	var head := SurfaceTool.new()
	head.begin(Mesh.PRIMITIVE_TRIANGLES)
	_arrow_head(head, (TURN_RING.x + TURN_RING.y) * 0.5, TURN_TO, -1.0, 0.0075)
	_hint_mesh(turn, "Head", head.commit(), &"turn")


## A flat triangle on the circle of [param radius] at [param angle], pointing
## along it: counter-clockwise for [param dir] 1, clockwise for -1.
static func _arrow_head(st: SurfaceTool, radius: float, angle: float, dir: float, size: float) -> void:
	var out := Vector3(cos(angle), sin(angle), 0.0)
	var along := Vector3(-sin(angle), cos(angle), 0.0) * dir
	var at := out * radius
	for v: Vector3 in [at + along * size, at - out * size * 0.75, at + out * size * 0.75]:
		st.add_vertex(v)


func _hint_mesh(parent: Node3D, node_name: String, mesh: Mesh, part: StringName) -> MeshInstance3D:
	if not _hint_mats.has(part):
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.disable_fog = true
		mat.albedo_color = Color.BLACK
		mat.render_priority = 7
		_hint_mats[part] = mat
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.material_override = _hint_mats[part]
	_finish_mesh(mi)
	parent.add_child(mi)
	return mi


## Additive, so [param amount] (0..1.6) only scales [param tint] down to black.
func _hint_tint(part: StringName, amount: float, tint: Color = HINT_TINT) -> void:
	var mat := _hint_mats.get(part) as StandardMaterial3D
	if mat != null:
		var k := clampf(amount, 0.0, 1.6) * float(HINT_GLOW[part])
		mat.albedo_color = Color(tint.r * k, tint.g * k, tint.b * k)


## The colour a hint part is lit at right now (tests).
func hint_color(part: StringName) -> Color:
	var mat := _hint_mats.get(part) as StandardMaterial3D
	return mat.albedo_color if mat != null else Color.BLACK
