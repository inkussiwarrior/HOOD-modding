class_name PingMarker
extends Node3D

## Middle-mouse ping: an upside-down triangle that pops in where the
## crosshair ray hit, stands off the surface along its normal, spins slowly
## and glows at the edges (a fresnel / "layer weight" look). The owner's name
## and distance are drawn by [WorldWaypointLayer] in screen space.
##
## The server relays every ping to all peers ([method Player.request_ping]);
## each player has one ping at a time, a new one replaces the old.

const GROUP := &"ping_marker"
## What a ping can land on: World, NPC, PlacedProp, LooseItem, Vehicle.
const RAY_MASK := 1 | 4 | 16 | 64 | 128
const RANGE := 250.0
const LIFETIME := 5.0
const HEIGHT := 0.7
const RADIUS := 0.38
## Gap between the surface and the triangle's tip.
const STANDOFF := 0.3
const SPIN_SPEED := 1.2
const SHADER := preload("res://shaders/ping_marker.gdshader")

var owner_peer := 0
var owner_name := ""
var color := Color(1.0, 0.82, 0.25)
var normal := Vector3.UP

var _spin: Node3D
var _ring: MeshInstance3D
var _age := 0.0
var _leaving := false


## Every peer: show [param owner]'s ping at [param at] on a surface facing
## [param surface_normal]. Replaces that player's previous ping.
static func spawn(owner: Player, at: Vector3, surface_normal: Vector3) -> PingMarker:
	var world := WorldRuntime.current
	if world == null or owner == null:
		return null
	for node: Node in owner.get_tree().get_nodes_in_group(GROUP):
		var old := node as PingMarker
		if old != null and old.owner_peer == owner.peer_id:
			old.queue_free()
	var marker := PingMarker.new()
	marker.name = "Ping_%d" % owner.peer_id
	marker.owner_peer = owner.peer_id
	marker.owner_name = owner.display_name
	marker.color = color_for(owner.peer_id)
	marker.normal = surface_normal.normalized() if surface_normal.length_squared() > 0.001 else Vector3.UP
	world.local_fx.add_child(marker)
	marker.global_transform = Transform3D(_basis_along(marker.normal), at)
	Sfx.play_at(&"ui_open", marker, -6.0, 1.35)
	return marker


## Bright per-player hue so a crew can tell whose ping (and map marker) is
## whose. Stepped by the player's session colour slot ([method
## NetManager.color_slot]), so no two players share one; the host (slot 0)
## keeps the hue peer 1 always had. A peer with no slot yet falls back to its id.
static func color_for(peer: int) -> Color:
	var slot := Net.color_slot(peer) if Net != null else -1
	var step := float(slot + 1) if slot >= 0 else float(peer)
	var hue := fposmod(0.13 + step * 0.37, 1.0)
	return Color.from_hsv(hue, 0.62, 1.0)


## Basis whose +Y is [param up]; the triangle stands out of the surface.
static func _basis_along(up: Vector3) -> Basis:
	var side := Vector3.FORWARD if absf(up.dot(Vector3.UP)) > 0.95 else Vector3.UP
	var x := side.cross(up).normalized()
	var z := x.cross(up).normalized()
	return Basis(x, up, z)


func _ready() -> void:
	add_to_group(GROUP)
	_spin = Node3D.new()
	_spin.name = "Spin"
	_spin.position = Vector3.UP * (STANDOFF + HEIGHT * 0.5)
	add_child(_spin)
	var tri := MeshInstance3D.new()
	tri.name = "Triangle"
	tri.mesh = _triangle_mesh()
	tri.material_override = _material(1.0)
	tri.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_spin.add_child(tri)
	# A ring that ripples out on the surface when the ping lands.
	_ring = MeshInstance3D.new()
	_ring.name = "Ripple"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.42
	torus.outer_radius = 0.5
	torus.rings = 24
	torus.ring_segments = 4
	_ring.mesh = torus
	_ring.material_override = _material(0.9)
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring.position = Vector3.UP * 0.03
	add_child(_ring)
	_pop_in()


static var _shared_mesh: ArrayMesh


## Three-sided pyramid, tip down (CylinderMesh stops at four sides): an
## upside-down triangle from every angle. Flat faces, so the fresnel rim
## lights the edges.
static func _triangle_mesh() -> ArrayMesh:
	if _shared_mesh != null:
		return _shared_mesh
	var top: Array[Vector3] = []
	for i in 3:
		var a := TAU * float(i) / 3.0
		top.append(Vector3(sin(a) * RADIUS, HEIGHT * 0.5, cos(a) * RADIUS))
	var tip := Vector3(0.0, -HEIGHT * 0.5, 0.0)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for v: Vector3 in [top[0], top[2], top[1]]:
		st.add_vertex(v)
	for i in 3:
		st.add_vertex(top[i])
		st.add_vertex(top[(i + 1) % 3])
		st.add_vertex(tip)
	st.generate_normals()
	_shared_mesh = st.commit()
	return _shared_mesh


func _material(alpha: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter(&"tint", Color(color.r, color.g, color.b, alpha))
	return mat


func _pop_in() -> void:
	_spin.scale = Vector3.ONE * 0.05
	var tween := create_tween()
	tween.tween_property(_spin, "scale", Vector3.ONE, 0.55) \
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
	_ring.scale = Vector3.ONE * 0.2
	var ripple := create_tween().set_parallel(true)
	ripple.tween_property(_ring, "scale", Vector3.ONE * 2.4, 0.7) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	ripple.tween_method(_set_ring_alpha, 0.9, 0.0, 0.7)


func _set_ring_alpha(alpha: float) -> void:
	var mat := _ring.material_override as ShaderMaterial
	if mat != null:
		mat.set_shader_parameter(&"tint", Color(color.r, color.g, color.b, alpha))


func _process(delta: float) -> void:
	_age += delta
	_spin.rotate_object_local(Vector3.UP, SPIN_SPEED * delta)
	# A gentle bob along the normal so it reads as alive.
	_spin.position = Vector3.UP * (STANDOFF + HEIGHT * 0.5 + sin(_age * 2.4) * 0.05)
	if _age >= LIFETIME and not _leaving:
		_leaving = true
		var tween := create_tween()
		tween.tween_property(_spin, "scale", Vector3.ONE * 0.01, 0.25) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
		tween.tween_callback(queue_free)


## Where the HUD hangs the name: just above the triangle.
func label_point() -> Vector3:
	var center := _spin.global_position if _spin != null else global_position
	return center + Vector3.UP * (HEIGHT * 0.5 + 0.15)


## 1 while showing, falling to 0 as it leaves.
func fade() -> float:
	if not _leaving:
		return 1.0
	return clampf(_spin.scale.x, 0.0, 1.0)
