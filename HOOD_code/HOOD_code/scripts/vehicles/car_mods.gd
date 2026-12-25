class_name CarMods
extends Node

## One car's Car Pimp look and tune ([CarModCatalog]), a child named
## `CarMods` that every [Vehicle] builds in its _ready.
##
## Look: the model's custom parts start hidden; the selection on
## [member Vehicle.net_mods] shows its parts, swaps the stock wheels, repaints
## the body and lights the underglow, and sets the car's speed /
## acceleration / steering multipliers. The customize view previews another
## selection locally ([method preview]) without touching the stats.
##
## Buying: the driver asks the host ([method request_buy]); the host checks the
## car is in a customize bay and driven by them, takes the price from their
## pocket cash and writes [member Vehicle.net_mods] (ServerSync: every peer,
## late joiners and NetInterest hand-backs; saved under "mods").

signal look_changed

## Underglow light: range over the car's larger footprint side, energy.
const GLOW_RANGE := 0.62
const GLOW_ENERGY := 2.4
## Strips under the sills run between the front and rear wheel arches: this
## much clear space (m) past each tyre's edge. A car without four wheels
## falls back to STRIP_LENGTH of its length.
const STRIP_ARCH_GAP := 0.22
const STRIP_LENGTH := 0.4
const STRIP_MIN := 0.4
const STRIP_SIZE := Vector2(0.05, 0.03)
## Strip height over the tyres' contact line: under every side skirt.
const STRIP_HEIGHT := 0.11

var car: Vehicle
var _key := ""
## Part node name -> node (hidden unless picked).
var _parts: Dictionary = {}
## Stock wheel MeshInstance3D -> its own mesh (put back for DEFAULT wheels).
var _stock_wheels: Dictionary = {}
var _wheel_slots: Array[String] = []
## Car-local bounds (body + wheels): the camera and the underglow use them.
var _bounds := AABB()
var _glow: Node3D
var _glow_light: OmniLight3D
var _glow_mat: StandardMaterial3D
var _glow_color := Color(0, 0, 0, 0)
var _lit := true
var _previewing := false
var _shown_paint := ""
## The body's paint before any mod ([method _factory_paint]).
var _stock_paint := ""


func _init(owner_car: Vehicle = null) -> void:
	car = owner_car
	name = "CarMods"


func _ready() -> void:
	set_process(false)
	set_physics_process(false)


## Hides the model's custom parts and seats the custom wheels on the stock
## wheel hubs (after [method Vehicle._bind_wheels]).
func bind() -> void:
	if car == null:
		return
	_key = CarModCatalog.model_key(car)
	var wanted := CarModCatalog.part_nodes(_key)
	var model := car.get_node_or_null(^"Model") as Node3D
	if model != null and not wanted.is_empty():
		var lookup: Dictionary = {}
		for name_: String in wanted:
			lookup[name_] = true
		for node: Node in model.find_children("*", "Node3D", true, false):
			if lookup.has(String(node.name)):
				_parts[String(node.name)] = node
				(node as Node3D).visible = false
	for slot: Dictionary in CarModCatalog.slots(car).values():
		if bool(slot.get("wheels", false)):
			_wheel_slots.append(String(slot["id"]))
			_seat_wheels(slot)
	_bounds = _measure_bounds(model)
	if car.paint_path.is_empty():
		_stock_paint = _body_paint(model)


## Car-local box round the body and wheels.
func bounds() -> AABB:
	return _bounds


## The selection the car owns ([member Vehicle.net_mods]).
func owned() -> Dictionary:
	return CarModCatalog.decode(car.net_mods) if car != null else {}


func is_previewing() -> bool:
	return _previewing


## [member Vehicle.net_mods] changed: stats always, the look unless a preview
## is up (it is redrawn when the preview ends).
func apply_owned() -> void:
	if car == null:
		return
	var selection := owned()
	car.mod_accel = CarModCatalog.multiplier(selection, "accel")
	car.mod_top_speed = CarModCatalog.multiplier(selection, "speed")
	car.mod_steer = CarModCatalog.multiplier(selection, "steer")
	if not _previewing:
		_show(selection)
	look_changed.emit()


## Local only: shows [param selection] on this peer's copy (the customize view).
func preview(selection: Dictionary) -> void:
	_previewing = true
	_show(selection)


## Back to the owned look.
func end_preview() -> void:
	if not _previewing:
		return
	_previewing = false
	_show(owned())


## Installed underglow stays lit on every peer, driven or parked; only a wreck
## puts it out ([method Vehicle._apply_wreck_look]).
func set_lit(on: bool) -> void:
	if _lit == on:
		return
	_lit = on
	_sync_glow()


func _show(selection: Dictionary) -> void:
	var showing: Dictionary = {}
	for slot: Dictionary in CarModCatalog.slots(car).values():
		var option := CarModCatalog.option_in(slot, CarModCatalog.chosen(selection, String(slot["id"])))
		for name_: String in option.get("nodes", []):
			showing[name_] = true
	for name_: String in _parts:
		var node := _parts[name_] as Node3D
		if is_instance_valid(node):
			node.visible = showing.has(name_)
	for slot_id: String in _wheel_slots:
		_show_stock_wheels(CarModCatalog.chosen(selection, slot_id) == CarModCatalog.DEFAULT)
	_show_paint(CarModCatalog.paint_texture(_key, selection))
	_glow_color = CarModCatalog.glow_color(selection)
	_sync_glow()


# --------------------------------------------------------------------------
# Wheels
# --------------------------------------------------------------------------

## Each custom wheel rides its corner's stock wheel mesh, so it spins, steers,
## culls and flies off a wreck with it.
func _seat_wheels(slot: Dictionary) -> void:
	var corners := _stock_by_corner()
	for option: Dictionary in slot["options"]:
		for name_: String in option.get("nodes", []):
			var part := _parts.get(name_) as Node3D
			var stock := corners.get(name_.right(2).to_upper()) as MeshInstance3D
			if part == null or stock == null:
				continue
			part.reparent(stock, true)


func _stock_by_corner() -> Dictionary:
	var out: Dictionary = {}
	var rows: Array = car.get(&"_wheels")
	for row: Dictionary in rows:
		var mesh := row.get("mesh") as MeshInstance3D
		if mesh == null:
			continue
		var tag := String(mesh.name).to_upper().replace("WHEEL", "").replace("_", "")
		tag = tag.replace("RL", "BL").replace("RR", "BR")
		if tag.length() >= 2:
			out[tag.right(2)] = mesh
	return out


func _show_stock_wheels(stock: bool) -> void:
	var rows: Array = car.get(&"_wheels")
	for row: Dictionary in rows:
		var mesh := row.get("mesh") as MeshInstance3D
		if mesh == null or not is_instance_valid(mesh):
			continue
		if not _stock_wheels.has(mesh):
			_stock_wheels[mesh] = mesh.mesh
		# The tyre geometry goes; the node stays (it carries the custom wheel).
		mesh.mesh = _stock_wheels[mesh] if stock else null


# --------------------------------------------------------------------------
# Paint
# --------------------------------------------------------------------------

## [param texture] on the body (and every part); "" = the factory paint.
func _show_paint(texture: String) -> void:
	var path := texture if not texture.is_empty() else _factory_paint()
	if path.is_empty() or path == _shown_paint:
		return
	var tex := load(path) as Texture2D
	var root := car.get_node_or_null(^"Model") as Node
	if tex == null or root == null:
		return
	_shown_paint = path
	var folder := path.get_base_dir()
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		car._retint_mesh(node as MeshInstance3D, tex, folder)


## What DEFAULT paint goes back to: [member Vehicle.paint_path], else the
## model's own paint as [method bind] found it. A packaged build lists no
## paint files in the model folder (DirAccess sees only `.import` files), so
## its cars have no paint_path, and a previewed or sold paint used to stay on
## the body until the next load.
func _factory_paint() -> String:
	return car.paint_path if not car.paint_path.is_empty() else _stock_paint


## The first paint texture (one in the model folder) the body draws with now.
func _body_paint(model: Node3D) -> String:
	if model == null:
		return ""
	var folder := car._paint_dir()
	for node: Node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh == null or mesh.mesh == null:
			continue
		for i in mesh.mesh.get_surface_count():
			var mat := mesh.get_surface_override_material(i)
			if mat == null:
				mat = mesh.mesh.surface_get_material(i)
			var tex := car._albedo_of(mat)
			if tex != null and not tex.resource_path.is_empty() and tex.resource_path.get_base_dir() == folder:
				return tex.resource_path
	return ""


# --------------------------------------------------------------------------
# Underglow
# --------------------------------------------------------------------------

func _sync_glow() -> void:
	var on := _glow_color.a > 0.0 and _lit and not car.net_wrecked
	if not on:
		if _glow != null:
			_glow.visible = false
		return
	if _glow == null:
		_build_glow()
	_glow_light.light_color = _glow_color
	_glow_mat.albedo_color = _glow_color
	_glow.visible = true


## One light under the chassis plus two unshaded strips under the sills,
## under Model so the body cull hides them with the car.
func _build_glow() -> void:
	var model := car.get_node_or_null(^"Model") as Node3D
	var host: Node3D = model if model != null else car
	_glow = Node3D.new()
	_glow.name = "Underglow"
	host.add_child(_glow)
	# Measured in car space, laid out in the model's frame so the strips tilt
	# with a body pitched in its scene. Every Model sits at identity today
	# (the hatchback's pitch went with its centre-of-mass fix), so it is car
	# space.
	_glow.transform = Transform3D.IDENTITY
	var box := _bounds if _bounds.size.length() > 0.1 else AABB(Vector3(-0.9, 0.0, -2.2), Vector3(1.8, 1.4, 4.4))
	var fwd: Vector3 = car.get(&"_forward")
	var along_z := absf(fwd.z) >= absf(fwd.x)
	var length := box.size.z if along_z else box.size.x
	var width := box.size.x if along_z else box.size.z
	var center := box.get_center()
	var floor_y := box.position.y
	_glow_light = OmniLight3D.new()
	_glow_light.name = "GlowLight"
	_glow_light.position = Vector3(center.x, floor_y + 0.12, center.z)
	_glow_light.omni_range = maxf(length, width) * GLOW_RANGE
	_glow_light.omni_attenuation = 0.8
	_glow_light.light_energy = GLOW_ENERGY
	_glow_light.light_specular = 0.0
	_glow_light.light_indirect_energy = 0.0
	_glow_light.light_volumetric_fog_energy = 0.0
	_glow_light.shadow_enabled = false
	_glow_light.light_bake_mode = Light3D.BAKE_DISABLED
	# An outdoor light (CORE: inside / outside lighting).
	_glow_light.light_cull_mask = BuildingInterior.OUTSIDE_LIGHT_MASK
	_glow_light.distance_fade_enabled = true
	_glow_light.distance_fade_begin = Vehicle.LIGHT_FADE_BEGIN
	_glow_light.distance_fade_length = Vehicle.LIGHT_FADE_LENGTH
	_glow.add_child(_glow_light)
	_glow_mat = StandardMaterial3D.new()
	_glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var axis := 2 if along_z else 0
	var span := strip_span()
	if span == Vector2.ZERO:
		var mid := center[axis]
		span = Vector2(mid - length * STRIP_LENGTH * 0.5, mid + length * STRIP_LENGTH * 0.5)
	var run := span.y - span.x
	var strip := BoxMesh.new()
	strip.size = Vector3(STRIP_SIZE.x, STRIP_SIZE.y, run) if along_z else Vector3(run, STRIP_SIZE.y, STRIP_SIZE.x)
	strip.material = _glow_mat
	var inset := _sill_inset(axis, width)
	for side: float in [-1.0, 1.0]:
		var bar := MeshInstance3D.new()
		bar.name = "GlowStrip%s" % ("L" if side < 0.0 else "R")
		bar.mesh = strip
		bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var at := Vector3(center.x, floor_y + STRIP_HEIGHT, center.z)
		at[axis] = (span.x + span.y) * 0.5
		at[2 - axis] += side * inset
		bar.position = at
		_glow.add_child(bar)


## Car-local stretch (min, max along the car) the sill strips cover: from
## behind the front tyres to ahead of the rear ones, STRIP_ARCH_GAP clear of
## each arch, worked out from the car's own wheels. ZERO without four wheels.
func strip_span() -> Vector2:
	var fwd: Vector3 = car.get(&"_forward")
	var axis := 2 if absf(fwd.z) >= absf(fwd.x) else 0
	var rows: Array = car.get(&"_wheels")
	var front: Array[float] = []
	var rear: Array[float] = []
	var radius := 0.0
	for row: Dictionary in rows:
		var hub: Vector3 = row.get("hub", Vector3.ZERO)
		(front if bool(row.get("steer", false)) else rear).append(hub[axis])
		radius = maxf(radius, float(row.get("radius", 0.3)))
	if front.size() < 2 or rear.size() < 2:
		return Vector2.ZERO
	var f := (front[0] + front[1]) * 0.5
	var r := (rear[0] + rear[1]) * 0.5
	var lo := minf(f, r) + radius + STRIP_ARCH_GAP
	var hi := maxf(f, r) - radius - STRIP_ARCH_GAP
	if hi - lo < STRIP_MIN:
		var mid := (f + r) * 0.5
		return Vector2(mid - STRIP_MIN * 0.5, mid + STRIP_MIN * 0.5)
	return Vector2(lo, hi)


## How far out from the centre line the strips sit: on the wheel line (under
## the sill, between the arches), never past the body.
func _sill_inset(axis: int, width: float) -> float:
	var across := 2 - axis
	var total := 0.0
	var count := 0
	for row: Dictionary in car.get(&"_wheels"):
		var hub: Vector3 = row.get("hub", Vector3.ZERO)
		total += absf(hub[across] - _bounds.get_center()[across])
		count += 1
	var body := width * 0.5 - 0.12
	if count == 0:
		return width * 0.5 - 0.22
	return minf(total / float(count), body)


# --------------------------------------------------------------------------
# Buying (host)
# --------------------------------------------------------------------------

## Driver: buy [param selection] (the whole wanted look and tune).
func request_buy(selection: Dictionary) -> void:
	if car == null:
		return
	var text := CarModCatalog.encode(selection)
	if NetUtil.is_server(car):
		_server_buy(car._local_peer(), text)
	else:
		_rpc_buy.rpc_id(NetUtil.SERVER_ID, text)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_buy(text: String) -> void:
	if car == null or not NetUtil.is_server(car):
		return
	_server_buy(multiplayer.get_remote_sender_id(), text)


## Host: checks, charges the pocket cash (the rest by card: [CardSellers])
## and writes the new selection. Returns
## what it charged (-1 when refused).
func _server_buy(peer: int, text: String) -> int:
	var player := NetUtil.player_for_peer(peer)
	if player == null:
		return -1
	if not car.is_driver(peer):
		car._tell_driver(peer, "Only the driver can pimp the ride.", UIManager.ToastKind.WARN)
		return -1
	if car.is_wrecked():
		return -1
	# Bought cars only: a stolen car keeps what it has but takes nothing new.
	if not car.is_owned():
		car._tell_driver(peer, CustomizeBay.NOT_OWNED_TEXT, UIManager.ToastKind.WARN)
		return -1
	if CustomizeBay.bay_holding(car, CustomizeBay.SERVER_MARGIN) == null:
		car._tell_driver(peer, "Park it in the bay first.", UIManager.ToastKind.WARN)
		return -1
	var have := owned()
	var want := CarModCatalog.clean(car, CarModCatalog.decode(text))
	if CarModCatalog.encode(want) == car.net_mods:
		car._tell_driver(peer, "Nothing to buy.", UIManager.ToastKind.INFO)
		return -1
	var price := CarModCatalog.cost(car, have, want)
	if price > 0 and not GameState.try_pay(price, CardSellers.CAR_MODS, player):
		car._tell_driver(peer, GameState.pay_refusal(price, CardSellers.CAR_MODS, player),
			UIManager.ToastKind.WARN)
		return -1
	car.net_mods = CarModCatalog.encode(want)
	# On disk now, not at the next 5-minute autosave: a game that closed
	# without its quit save (a crash, a killed process) came back with the
	# car from the last autosave and none of the mods paid for since.
	SaveGame.save_soon()
	car._purchase_fx.rpc(peer)
	car._tell_driver(peer, "Fresh. %s." % GameState.format_money(price), UIManager.ToastKind.GOOD)
	return price


# --------------------------------------------------------------------------

func _measure_bounds(model: Node3D) -> AABB:
	var to_car := car.global_transform.affine_inverse()
	var box := AABB()
	var first := true
	var meshes: Array[MeshInstance3D] = []
	if model != null:
		for node: Node in model.find_children("*", "MeshInstance3D", true, false):
			var mesh := node as MeshInstance3D
			if mesh.mesh != null and mesh.is_visible_in_tree():
				meshes.append(mesh)
	var rows: Array = car.get(&"_wheels")
	for row: Dictionary in rows:
		var wheel := row.get("mesh") as MeshInstance3D
		if wheel != null and wheel.mesh != null:
			meshes.append(wheel)
	for mesh: MeshInstance3D in meshes:
		var part := (to_car * mesh.global_transform) * mesh.mesh.get_aabb()
		box = part if first else box.merge(part)
		first = false
	return box
