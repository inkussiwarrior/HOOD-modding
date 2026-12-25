class_name CircuitNode
extends StaticBody3D

const PropMesh := preload("res://scripts/props/prop_finish.gd")

## Placeable wiring piece. Wires, splitters, switches, fuse boxes and rack
## inlets share this script; [member kind] picks the look, port count and E-key.
## Rack inlets have no E overlay — look at the printers, wire the rack with LMB.
## A fuse box (`fuse_out`, a world fixture in owned places) is live on its own:
## [CircuitNet] floods power out from every one.
## A clip (`pin`) holds a cable run on a wall or the ceiling: built by
## [CircuitNet] on every peer, two ports, no collision, never a placed prop.
## A water port (`water`: a pump's outlet, a sprinkler's inlet) takes water
## pipes, never wires; [member water_source] marks a pump's outlet, wet while
## its machine's `PowerInlet` is live. Its host hears [method apply_water]
## (`set_water_flowing`).

@export var kind: StringName = &"wire"
@export var port_count: int = 2
@export var item_id: StringName = &"circuit_wire"
@export var port_height: float = 0.12
## Scene marker for the cable socket / live LED. Move this in the editor.
@export var port_path: NodePath = ^"Port"
## World fixtures (fuse boxes) are not refunded by destroy mode.
@export var world_fixture: bool = false
## A water port that pushes water out while the `PowerInlet` beside it (same
## parent) has power: the water pump's outlet.
@export var water_source: bool = false

var switch_on: bool = false
var powered: bool = false
## A water port with water reaching it ([method CircuitNet.is_water_flowing]).
var wet: bool = false

var _live_mesh: MeshInstance3D
var _lever: MeshInstance3D
var _interactable: Interactable


func _ready() -> void:
	if not world_fixture and not has_meta(&"build_ghost"):
		add_to_group(&"placed_prop")
	add_to_group(CircuitNet.GROUP)
	set_meta(&"prop_item_id", item_id)
	collision_layer = 16
	collision_mask = 0
	_build()
	if is_source():
		CircuitNet.source_added()
	else:
		CircuitNet.node_added(self)
	tree_exiting.connect(_on_tree_exiting)


func _on_tree_exiting() -> void:
	if CircuitNet != null:
		CircuitNet.drop_node(self)


func port_point() -> Vector3:
	var port := _port_node()
	if port != null:
		return port.global_position
	return global_position + global_transform.basis.y * port_height


func display_label() -> String:
	match kind:
		&"water":
			var host := ItemDB.get_item(item_id)
			return host.display_name if host != null else "Water Sprinkler"
		&"splitter":
			return "Splitter"
		&"switch":
			return "Switch"
		&"fuse_out":
			return "Fuse Box"
		&"load":
			return "Power Inlet"
		&"pin":
			return "Wire Clip"
		_:
			return "Wire"


## A pipe port: pipes only ([constant CircuitNet.PIPE_ITEMS]), never wires.
func is_water() -> bool:
	return kind == &"water"


func shows_voltage() -> bool:
	return kind == &"fuse_out"


## A fuse box: always live, the root of every powered line.
func is_source() -> bool:
	return kind == &"fuse_out" and not has_meta(&"build_ghost")


func has_free_port() -> bool:
	return CircuitNet.neighbors_of(self).size() < port_count


func used_ports() -> int:
	return CircuitNet.neighbors_of(self).size()


## What a cable refused for want of a free end ([method has_free_port]) says,
## on the toast and the hover prompt: a whole line per device, so every
## language words it its own way.
func full_text() -> String:
	match kind:
		&"splitter":
			return "Splitter wires are full."
		&"switch":
			return "Switch wires are full."
		&"fuse_out":
			return "Fuse box wires are full."
		&"load":
			return "Power inlet wires are full."
		&"pin":
			return "Wire clip is full."
		&"water":
			return "Pipe ports are full."
		_:
			return "No free ends left."


func apply_power(live: bool) -> void:
	powered = live
	if _live_mesh != null:
		_live_mesh.material_override = RetroStyle.material(
			Color(0.95, 0.62, 0.22) if live else Color(0.38, 0.26, 0.16),
			RetroStyle.TextureKind.METAL, Vector2.ONE, 1.4 if live else 0.0)
	var host := get_parent()
	if kind == &"load" and host != null and host.has_method("set_circuit_live"):
		host.call("set_circuit_live", live)


## Water reaches this port (or no longer does): its host (a sprinkler) starts
## or stops watering. Every peer, from [method CircuitNet._recompute_power].
func apply_water(on: bool) -> void:
	wet = on
	var host := get_parent()
	if host != null and host.has_method("set_water_flowing"):
		host.call("set_water_flowing", on)


func apply_switch(on: bool) -> void:
	switch_on = on
	_apply_lever()


func request_toggle() -> void:
	if kind != &"switch":
		return
	if NetUtil.is_server(self):
		_server_toggle()
	else:
		_rpc_request_toggle.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_toggle() -> void:
	if multiplayer.is_server():
		# Only from someone at the switch (any client could flip any breaker
		# on the map).
		var player := NetUtil.sender_player(self)
		if player == null or player.is_dead() \
				or player.global_position.distance_to(global_position) > 8.0:
			return
		_server_toggle()


func _server_toggle() -> void:
	switch_on = not switch_on
	_apply_lever()
	Sfx.play_at(&"ui_click", self, -10.0)
	CircuitNet.notify_switch_changed()
	if multiplayer.multiplayer_peer != null:
		_rpc_set_switch.rpc(switch_on)


@rpc("authority", "call_remote", "reliable")
func _rpc_set_switch(on: bool) -> void:
	if not NetUtil.from_server(self):
		return
	apply_switch(on)


func _apply_lever() -> void:
	if _lever == null:
		return
	_lever.rotation_degrees.z = -38.0 if switch_on else 38.0
	_lever.material_override = RetroStyle.material(
		Color(0.86, 0.28, 0.22) if switch_on else Color(0.32, 0.34, 0.38),
		RetroStyle.TextureKind.METAL, Vector2.ONE, 0.8 if switch_on else 0.0)


func _build() -> void:
	match kind:
		&"splitter":
			_build_splitter()
		&"switch":
			_build_switch()
		&"load":
			_build_inlet()
		&"pin":
			_build_pin()
		&"water":
			_build_water()
		&"fuse_out":
			if get_node_or_null("Model") == null:
				_build_fixture()
			else:
				_normalize_imported_model()
				PropMesh.flatten(get_node_or_null("Model"))
				_ensure_model_collision()
				_bind_scene_port()
		_:
			_build_wire()
	if kind != &"load":
		_add_interactable()
	apply_power(is_source())
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))


func _build_wire() -> void:
	_add_shape(Vector3(0.28, 0.10, 0.28), Vector3(0.0, 0.05, 0.0))
	_add_box("Spool", Vector3(0.22, 0.07, 0.22), Vector3(0.0, 0.04, 0.0),
		Color(0.36, 0.24, 0.16), RetroStyle.TextureKind.PLANKS)
	_live_mesh = _add_box("Coil", Vector3(0.18, 0.08, 0.18), Vector3(0.0, 0.10, 0.0),
		Color(0.62, 0.42, 0.18), RetroStyle.TextureKind.METAL)
	_add_box("Peg", Vector3(0.04, 0.06, 0.04), Vector3(0.0, 0.16, 0.0),
		Color(0.28, 0.28, 0.30), RetroStyle.TextureKind.METAL)
	port_height = 0.18


## A pipe socket: the host scene draws it (and may give it a `Shape`); a
## bare one gets a small block so it can be aimed at.
func _build_water() -> void:
	if get_node_or_null("Shape") == null:
		_add_shape(Vector3(0.1, 0.1, 0.1), Vector3(0.0, 0.05, 0.0))
	port_height = 0.06


## A small black clip, +Y out of the surface; the cable rides its port.
func _build_pin() -> void:
	collision_layer = 0
	var dark := RetroStyle.material(Color(0.09, 0.09, 0.1), RetroStyle.TextureKind.METAL)
	for part: Array in [["Base", 0.022, 0.018, 0.009], ["Cap", 0.016, 0.01, CircuitNet.PIN_LIFT + 0.022]]:  # NO_TRANSLATE
		var mi := MeshInstance3D.new()
		mi.name = String(part[0])
		var mesh := CylinderMesh.new()
		mesh.top_radius = float(part[1])
		mesh.bottom_radius = float(part[1])
		mesh.height = float(part[2])
		mesh.radial_segments = 8
		mesh.rings = 1
		mi.mesh = mesh
		mi.position = Vector3(0.0, float(part[3]), 0.0)
		mi.material_override = dark
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
	port_height = CircuitNet.PIN_LIFT


func _build_splitter() -> void:
	_add_shape(Vector3(0.36, 0.12, 0.36), Vector3(0.0, 0.06, 0.0))
	_add_box("Plate", Vector3(0.32, 0.04, 0.32), Vector3(0.0, 0.03, 0.0),
		Color(0.30, 0.32, 0.34), RetroStyle.TextureKind.METAL)
	_live_mesh = _add_box("Hub", Vector3(0.12, 0.08, 0.12), Vector3(0.0, 0.09, 0.0),
		Color(0.62, 0.42, 0.18), RetroStyle.TextureKind.METAL)
	_add_box("ArmA", Vector3(0.22, 0.03, 0.04), Vector3(0.10, 0.07, 0.0),
		Color(0.40, 0.28, 0.16), RetroStyle.TextureKind.METAL)
	_add_box("ArmB", Vector3(0.04, 0.03, 0.22), Vector3(0.0, 0.07, 0.10),
		Color(0.40, 0.28, 0.16), RetroStyle.TextureKind.METAL)
	_add_box("ArmC", Vector3(0.04, 0.03, 0.22), Vector3(0.0, 0.07, -0.10),
		Color(0.40, 0.28, 0.16), RetroStyle.TextureKind.METAL)
	_add_box("ArmD", Vector3(0.22, 0.03, 0.04), Vector3(-0.10, 0.07, 0.0),
		Color(0.40, 0.28, 0.16), RetroStyle.TextureKind.METAL)
	port_height = 0.14


func _bind_scene_port() -> void:
	var lamp := _find_lamp()
	if lamp != null:
		_live_mesh = lamp


func _port_node() -> Node3D:
	if not port_path.is_empty():
		var named := get_node_or_null(port_path) as Node3D
		if named != null:
			return named
	for path: NodePath in [^"Port", ^"Model/Port"]:
		var found := get_node_or_null(path) as Node3D
		if found != null:
			return found
	return null


func _find_lamp() -> MeshInstance3D:
	var direct := get_node_or_null("Lamp") as MeshInstance3D
	if direct != null:
		return direct
	var port := _port_node()
	if port != null:
		var child := port.get_node_or_null("Lamp") as MeshInstance3D
		if child != null:
			return child
	return get_node_or_null("Model/Port/Lamp") as MeshInstance3D


func _normalize_imported_model() -> void:
	var model := get_node_or_null("Model") as Node3D
	if model == null:
		return
	var longest := 0.0
	for node: Node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		longest = maxf(longest, mi.mesh.get_aabb().size.length())
	if longest > 20.0:
		model.scale *= 0.01


func _ensure_model_collision() -> void:
	if get_node_or_null("Shape") != null:
		return
	var model := get_node_or_null("Model") as Node3D
	if model == null:
		return
	var aabb := AABB()
	var started := false
	for node: Node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var xform := mi.transform
		var current: Node = mi.get_parent()
		while current != null and current != self:
			if current is Node3D:
				xform = (current as Node3D).transform * xform
			current = current.get_parent()
		var piece := xform * mi.mesh.get_aabb()
		if not started:
			aabb = piece
			started = true
		else:
			aabb = aabb.merge(piece)
	if not started:
		_add_shape(Vector3(0.36, 0.5, 0.32), Vector3(0.0, 0.25, 0.0))
		port_height = 0.4
		return
	_add_shape(aabb.size.max(Vector3(0.12, 0.12, 0.12)), aabb.get_center())
	port_height = aabb.position.y + aabb.size.y * 0.85


func _build_inlet() -> void:
	_add_shape(Vector3(0.16, 0.14, 0.12), Vector3(0.0, 0.08, 0.0))
	_live_mesh = _add_box("Socket", Vector3(0.10, 0.08, 0.08), Vector3(0.0, 0.08, 0.0),
		Color(0.62, 0.42, 0.18), RetroStyle.TextureKind.METAL)
	port_height = 0.12


func _build_fixture() -> void:
	_add_shape(Vector3(0.32, 0.36, 0.28), Vector3(0.0, 0.18, 0.0))
	_add_box("Body", Vector3(0.28, 0.32, 0.24), Vector3(0.0, 0.16, 0.0),
		Color(0.28, 0.30, 0.32), RetroStyle.TextureKind.METAL)
	_live_mesh = _add_box("Lamp", Vector3(0.08, 0.04, 0.08), Vector3(0.0, 0.34, 0.0),
		Color(0.62, 0.42, 0.18), RetroStyle.TextureKind.METAL)
	port_height = 0.28


func _build_switch() -> void:
	_add_shape(Vector3(0.26, 0.20, 0.22), Vector3(0.0, 0.10, 0.0))
	_add_box("Box", Vector3(0.22, 0.16, 0.16), Vector3(0.0, 0.09, 0.0),
		Color(0.34, 0.36, 0.38), RetroStyle.TextureKind.METAL)
	_live_mesh = _add_box("Contacts", Vector3(0.16, 0.03, 0.04), Vector3(0.0, 0.18, 0.0),
		Color(0.62, 0.42, 0.18), RetroStyle.TextureKind.METAL)
	_lever = _add_box("Lever", Vector3(0.04, 0.16, 0.04), Vector3(0.0, 0.22, 0.0),
		Color(0.32, 0.34, 0.38), RetroStyle.TextureKind.METAL)
	port_height = 0.20
	_apply_lever()


func _add_shape(size: Vector3, pos: Vector3) -> void:
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var box := BoxShape3D.new()
	box.size = size
	col.shape = box
	col.position = pos
	add_child(col)


func _add_box(node_name: String, size: Vector3, pos: Vector3, color: Color,
		kind_tex: RetroStyle.TextureKind) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = RetroStyle.material(color, kind_tex)
	add_child(mi)
	return mi


func _add_interactable() -> void:
	# A host scene may author the use volume itself (the sprinkler frame: one
	# box per bar, so the aim takes the frame and not the plant under it).
	var area := get_node_or_null(^"Interactable") as Interactable
	var authored := area != null
	if not authored:
		area = Interactable.new()
		area.name = "Interactable"
	area.display_name = display_label()
	area.verb = _verb()
	area.max_distance = 2.6
	area.visual_root_path = ^".."
	if shows_voltage():
		area.opens_window = &"fuse_box"
	# E does nothing on a pipe port (LMB plugs, RMB unplugs): no E keycap.
	if is_water():
		area.prompt_key = ""
	if authored:
		_finish_interactable(area)
		return
	add_child(area)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	var body := get_node_or_null("Shape") as CollisionShape3D
	if kind == &"load":
		box.size = Vector3(0.28, 0.22, 0.22)
		col.position = Vector3(0.0, 0.10, 0.0)
	elif kind == &"pin":
		box.size = Vector3(0.16, 0.12, 0.16)
		col.position = Vector3(0.0, port_height, 0.0)
	elif body != null and body.shape is BoxShape3D:
		var hull := body.shape as BoxShape3D
		box.size = hull.size + Vector3(0.1, 0.1, 0.1)
		col.position = body.position
	elif shows_voltage():
		box.size = Vector3(0.72, 0.85, 0.62)
		col.position.y = 0.42
	else:
		box.size = Vector3(0.5, 0.5, 0.5)
		col.position.y = 0.18
	col.shape = box
	area.add_child(col)
	_finish_interactable(area)


func _finish_interactable(area: Interactable) -> void:
	area.refresh_visuals()
	area.interacted.connect(_on_interacted)
	_interactable = area
	area.prompt_provider = _prompt


func _verb() -> String:
	if kind == &"switch":
		return "Toggle"
	if shows_voltage():
		return "Check"
	return "Look"


func _prompt(_player: Node) -> String:
	var verb := _verb()
	var bits := _prompt_bits(_player, display_label() if verb == "Look" else Loc.verb_object(verb, display_label()))
	# A pump or sprinkler says, after its name, whether it runs / gets water.
	var host := get_parent()
	if is_water() and host != null and host.has_method("status_text") and not CircuitNet.is_linking():
		bits.insert(1, String(host.call("status_text")))
	return "  ".join(bits)


## The prompt without the name: the plug / unplug keys (or the full-ends
## line), the device's name only when there is nothing else. The key row under
## a host's HUD readout ([method WaterPump.prompt_text]).
func action_prompt(player: Node) -> String:
	var bits := _prompt_bits(player, "")
	if not bits.is_empty() and bits[0] == "":
		bits.remove_at(0)
	return display_label() if bits.is_empty() else "  ".join(bits)


## The node whose readout the HUD shows when [param target] (an aimed
## Interactable) is this kind of port's use volume: a water port's machine
## with a [code]readout_text[/code] (the [WaterPump]), else null.
static func readout_host(target: Node) -> Node:
	var node := target.get_parent() as CircuitNode if target != null else null
	if node == null or not node.is_water():
		return null
	var host := node.get_parent()
	return host if host != null and host.has_method("readout_text") else null


## [param head] (the name, or "") then the keys, in tooltip order.
func _prompt_bits(player: Node, head: String) -> PackedStringArray:
	# The tooltip draws E first as a keycap; the other keys follow inline.
	var verb := _verb()
	var bits: PackedStringArray = [head]
	# Every end used: where a Plug key would show (wiring, or a wire in the
	# bag) the line says so instead (a plain "Splitter" name gives way to it,
	# the device is named in it).
	var full := not has_free_port()
	var has_span := CircuitNet.has_span_for(self, player)
	if full and (CircuitNet.is_linking() or has_span):
		if verb == "Look":
			bits[0] = full_text()
		else:
			bits.append(full_text())
	if CircuitNet.is_linking():
		if CircuitNet.linking_from() == self:
			bits.append("[alt_use_item] Cancel wiring")
		elif not full and CircuitNet.linking_from().is_water() == is_water():
			bits.append("[use_item] Plug in")
		return bits
	if not full and has_span:
		bits.append("[use_item] Plug")
	if used_ports() > 0:
		bits.append("[alt_use_item] Unplug")
	return bits


func _on_interacted(player: Node) -> void:
	CircuitNet.handle_interact(self, player)


func to_save_state() -> Dictionary:
	return {"switch_on": switch_on}


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	if kind == &"switch":
		apply_switch(bool((data as Dictionary).get("switch_on", switch_on)))
