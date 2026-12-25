class_name StorageSocketBoxes
extends Node3D

## In-world corner outlines on the free sockets of the furniture the local
## player looks into: a low box cut down to its corner ticks, lying on the
## socket, so it reads as "something fits here". Only the open drawers /
## doors of that one piece, and only round the crosshair: an outline is full
## within [constant NEAR] of the aim point and gone past [constant FAR], so a
## 30-socket shelf shows a few boxes where you look, not a wall of lines.
##
## Cost: one shared line mesh and one material for every box; one
## [MultiMeshInstance3D] per open volume of the piece (a few at most). The
## sockets are re-read every [constant REFRESH] seconds; with nothing aimed
## into the node fades out, hides and stops processing. Lives under the
## world's LocalFx; the HUD drives it ([method show_for]).

const SHADER := preload("res://shaders/storage_socket.gdshader")
## Seconds between socket re-reads while shown.
const REFRESH := 0.12
const FADE_IN := 0.16
const FADE_OUT := 0.12
## Share of each box edge a corner tick covers.
const TICK := 0.3
## Metres from the aim point: full outline inside NEAR, none past FAR.
const NEAR := 0.3
const FAR := 0.9

static var _mesh: ArrayMesh
static var _material: ShaderMaterial

var _container: StorageContainer
var _aim := Vector3.INF
var _aim_drawn := Vector3.INF
var _pool: Array[MultiMeshInstance3D] = []
var _volumes: Array[StorageVolume] = []
## Per pooled instance: local box centres of the outlined sockets.
var _centres: Array[PackedVector3Array] = []
## Per pooled instance: each outline's strength (0-1), as last drawn.
var _strength: Array[PackedFloat32Array] = []
var _refresh := 0.0
var _fade := 0.0


func _ready() -> void:
	name = "StorageSocketBoxes"
	top_level = true
	visible = false
	set_process(false)


## Outline [param c]'s free sockets round [param aim] (world; null: fade out).
## A piece that is gone (moved away, destroyed, picked up) drops its outlines
## at once instead of fading them where it stood.
func show_for(c: StorageContainer, aim: Vector3 = Vector3.INF) -> void:
	if c != null and not StorageSockets.present(c):
		c = null
	_aim = aim if c != null else Vector3.INF
	if c == _container:
		return
	if _container != null and not StorageSockets.present(_container):
		_drop()
	_container = c
	_refresh = 0.0
	if c != null:
		visible = true
		set_process(true)


## Free sockets outlined right now, faded or not (for tests).
func shown_count() -> int:
	var n := 0
	for mmi: MultiMeshInstance3D in _pool:
		if mmi.visible and mmi.multimesh != null:
			n += mmi.multimesh.visible_instance_count
	return n


## Outlines drawn at more than half strength (for tests).
func lit_count() -> int:
	var n := 0
	for i in mini(_volumes.size(), _strength.size()):
		for a: float in _strength[i]:
			if a > 0.5:
				n += 1
	return n


func shown_for() -> StorageContainer:
	return _container if is_instance_valid(_container) else null


func _process(delta: float) -> void:
	if _container != null and not StorageSockets.present(_container):
		_container = null
		_drop()
	var live := _container != null
	_fade = move_toward(_fade, 1.0 if live else 0.0, delta / (FADE_IN if live else FADE_OUT))
	if not live and _fade <= 0.0:
		_drop()
		return
	var rebuilt := false
	if live:
		_refresh -= delta
		if _refresh <= 0.0:
			_refresh = REFRESH
			_rebuild()
			rebuilt = true
	# Drawers slide and doors swing: ride the volumes every frame.
	for i in _volumes.size():
		var vol := _volumes[i]
		if is_instance_valid(vol) and vol.is_inside_tree():
			_pool[i].global_transform = vol.global_transform
		_pool[i].set_instance_shader_parameter(&"fade", _fade)
	if live and (rebuilt or _aim.distance_squared_to(_aim_drawn) > 0.0001):
		_light_round_aim()


## Every outline off now, no fade (nothing aimed into, or the piece is gone).
func _drop() -> void:
	for mmi: MultiMeshInstance3D in _pool:
		mmi.visible = false
	_volumes.clear()
	_fade = 0.0
	visible = false
	set_process(false)


## Each outline's strength from its distance to the aim point.
func _light_round_aim() -> void:
	_aim_drawn = _aim
	for i in _volumes.size():
		var vol := _volumes[i]
		if not is_instance_valid(vol):
			continue
		var mm := _pool[i].multimesh
		var centres := _centres[i]
		var strength := PackedFloat32Array()
		strength.resize(centres.size())
		for k in centres.size():
			var d := vol.to_global(centres[k]).distance_to(_aim) if _aim.is_finite() else FAR
			strength[k] = 1.0 - smoothstep(NEAR, FAR, d)
			mm.set_instance_custom_data(k, Color(1, 1, 1, strength[k]))
		_strength[i] = strength


func _rebuild() -> void:
	_volumes.clear()
	for vol: StorageVolume in StorageSockets.volumes_of(_container):
		if vol.is_open():
			_volumes.append(vol)
	while _pool.size() < _volumes.size():
		_pool.append(_make_instance())
		_centres.append(PackedVector3Array())
		_strength.append(PackedFloat32Array())
	for i in _pool.size():
		var mmi := _pool[i]
		if i >= _volumes.size():
			mmi.visible = false
			continue
		var vol := _volumes[i]
		var taken := vol.socket_bodies()
		var mm := mmi.multimesh
		if mm.instance_count < taken.size():
			mm.instance_count = taken.size()
		var centres := PackedVector3Array()
		for socket in taken.size():
			if taken[socket] != null:
				continue
			var box := vol.socket_box(socket)
			mm.set_instance_transform(centres.size(), Transform3D(Basis.from_scale(box.size), box.get_center()))
			centres.append(box.get_center())
		_centres[i] = centres
		mm.visible_instance_count = centres.size()
		mmi.visible = not centres.is_empty()
		mmi.global_transform = vol.global_transform


func _make_instance() -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = _corner_mesh()
	mm.instance_count = 0
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Sockets%d" % _pool.size()
	mmi.multimesh = mm
	mmi.material_override = _shared_material()
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mmi.top_level = true
	mmi.visible = false
	add_child(mmi)
	return mmi


## One box with the shared look, for the session's prewarm
## ([method BuildController.warm_ghost_looks] stands it out of sight with the
## ghosts): its pipelines compile on the engine's workers then. The first
## outline otherwise compiled them in the frame a player first looked into a
## drawer (72 ms render setup on the dev PC with a cold pipeline cache).
static func warm_instance() -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = _corner_mesh()
	mm.instance_count = 1
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "SocketBoxWarm"
	mmi.multimesh = mm
	mmi.material_override = _shared_material()
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	return mmi


static func _shared_material() -> ShaderMaterial:
	if _material == null:
		_material = ShaderMaterial.new()
		_material.shader = SHADER
	return _material


## A unit box (-0.5..0.5) cut down to three ticks at each corner.
static func _corner_mesh() -> ArrayMesh:
	if _mesh != null:
		return _mesh
	var points := PackedVector3Array()
	for i in 8:
		var corner := Vector3(-0.5 if i & 1 == 0 else 0.5, -0.5 if i & 2 == 0 else 0.5,
			-0.5 if i & 4 == 0 else 0.5)
		for axis in 3:
			var inward := Vector3.ZERO
			inward[axis] = -signf(corner[axis]) * TICK
			points.append(corner)
			points.append(corner + inward)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	_mesh = ArrayMesh.new()
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	return _mesh
