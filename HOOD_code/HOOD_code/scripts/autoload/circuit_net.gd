extends Node

## Lightweight wiring. No physics, no per-frame simulation.
##
## Hold a wire in the bag. LMB two devices to stretch a cable. RMB unplugs.
## Power flood-fills from every fuse box (`fuse_out`): each one is live on its
## own, no feed needed. Switches pass power when on.
##
## Wall and ceiling clips: while running a cable, LMB a wall or the ceiling
## clips it there ([method request_pin]): the host adds a clip ([CircuitNode]
## kind `pin`, two ports, built by every peer under [constant CABLES_NAME])
## and spends one wire on the span to it; the run goes on from the clip. Each
## span is its own piece: destroy mode takes one off ([method span_on_aim],
## [method server_cut]) and refunds its wire. A clip with no span left goes.
##
## Every cable is black and shares one material ([constant CABLE_SHADER]);
## a live one carries a light streak from its fuse box toward the device,
## all through instance uniforms set when the circuit changes.
##
## Water pipes ride the same links: a link between two water ports
## ([method CircuitNode.is_water]: a pump's outlet, a sprinkler) is a pipe,
## paid with a [constant PIPE_ITEMS] unit, drawn as a thin dark hose
## ([constant PIPE_RADIUS], [constant PIPE_COLOR], a shallow arch:
## [method _pipe_sag]) and never clipped to walls.
## Wires and pipes never join. Water floods out of every pump outlet
## ([member CircuitNode.water_source]) whose machine has power and water in
## its tank (`has_water()`), along pipes only; a wet port hears [method
## CircuitNode.apply_water] on every peer.

const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
const CABLE_SHADER := preload("res://shaders/power_cable.gdshader")

const GROUP := &"circuit"
const MAX_RANGE := 16.0
const CABLES_NAME := "CircuitCables"
const CABLE_RADIUS := 0.02
## Every cable's colour, powered or not (the live streak rides on top).
const WIRE_COLOR := Color(0.03, 0.03, 0.034)
## Clip node names: `WirePin<n>` under [constant CABLES_NAME].
const PIN_PREFIX := "WirePin"
## How far from the eye a wall or ceiling can be clipped.
const PIN_REACH := 5.0
## The cable's centre off the surface at a clip (the clip's port).
const PIN_LIFT := 0.026
## Zone tests for clips and spans run this far off the surface, into the room
## (a ceiling sits on a zone's top face).
const ZONE_PULL := 0.25
## Destroy aim: how close the crosshair ray must pass a cable.
const SPAN_PICK := 0.08
## A cable this far behind the first wall or prop hit still counts (it lies
## on that surface).
const SPAN_SLACK := 0.12
const PIN_SURFACE_TEXT := "Clip it to a wall or the ceiling."
## Bag items a span can be run with, spent in this order: the plain Wire,
## then Long Wire w/ Adaptors (dumpster loot that reads as a wire; it was
## refused with "Need a wire in your bag." while the bag held a stack). An
## unplugged span always gives a plain Wire back ([method _give_wires]).
const WIRE_ITEMS: Array[StringName] = [&"circuit_wire", &"long_wire_adaptor"]
const NO_WIRE_TEXT := "Need a wire in your bag."
## Bag items a water pipe span is paid with (and refunded as, the first one).
const PIPE_ITEMS: Array[StringName] = [&"water_pipe"]
const NO_PIPE_TEXT := "Need a water pipe in your bag."
## A wire end on a pipe port or a pipe end on a power device.
const MIXED_TEXT := "Pipes join pumps and sprinklers. Wires carry power."
const PIPE_CLIP_TEXT := "Pipes run straight from port to port."
## A pipe is a thin dark grey hose; flowing water is a pale blue streak from
## the pump on (the cable shader's streak).
const PIPE_RADIUS := 0.016
const PIPE_COLOR := Color(0.15, 0.16, 0.17)
const PIPE_FLOW_COLOR := Color(0.55, 0.82, 1.0)

var _links: Array[Dictionary] = []   # { "a": NodePath, "b": NodePath }
var _meshes: Dictionary = {}         # key -> MeshInstance3D
var _powered: Dictionary = {}        # NodePath -> bool
## Live nodes: NodePath -> [metres of cable from its fuse box, phase 0..1].
var _pulse: Dictionary = {}
## Wet water ports: NodePath -> [metres of pipe from its pump, phase 0..1,
## the pump outlet's NodePath].
var _wet: Dictionary = {}
## Per cable key: its centre line (global points) and its length.
var _points: Dictionary = {}
var _lengths: Dictionary = {}
## Clips: name -> [position, surface normal] (the host's list, synced and saved).
var _pins: Dictionary = {}
var _pin_nodes: Dictionary = {}      # name -> CircuitNode
var _next_pin := 1
## A client waiting for the host to answer a clip (msec); clicks wait meanwhile.
var _pin_wait_until := 0
var _linking_from: CircuitNode
var _ghost: MeshInstance3D
var _cable_mat: ShaderMaterial
var _pipe_mat: ShaderMaterial
var _ghost_mat: StandardMaterial3D
## A fuse box entered the tree: one deferred cable redraw + flood fill.
var _source_queued := false
var _removed_ref: RegEx


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	if Net.has_signal("session_ended"):
		Net.session_ended.connect(func(_reason: String) -> void: clear())
	if Net.has_signal("peer_ready"):
		Net.peer_ready.connect(_on_peer_ready)


func clear() -> void:
	_linking_from = null
	_links.clear()
	_powered.clear()
	_pulse.clear()
	_wet.clear()
	for key: Variant in _meshes:
		var mesh: MeshInstance3D = _meshes[key]
		if is_instance_valid(mesh):
			mesh.queue_free()
	_meshes.clear()
	_points.clear()
	_lengths.clear()
	_clear_pins()
	_next_pin = 1
	_pin_wait_until = 0
	if is_instance_valid(_ghost):
		_ghost.queue_free()
	_ghost = null
	set_process(false)


func is_linking() -> bool:
	return is_instance_valid(_linking_from)


func linking_from() -> CircuitNode:
	return _linking_from if is_instance_valid(_linking_from) else null


func linking_label() -> String:
	var node := linking_from()
	return node.display_label() if node != null else "device"


func cable_count() -> int:
	return _links.size()


func longest_cable_length() -> float:
	var best := 0.0
	for key: Variant in _meshes:
		var mesh: MeshInstance3D = _meshes[key]
		if mesh == null or not is_instance_valid(mesh) or mesh.mesh == null:
			continue
		best = maxf(best, mesh.mesh.get_aabb().size.length())
	return best


func are_linked(a: Variant, b: Variant) -> bool:
	if not (a is Node) or not (b is Node):
		return false
	if not is_instance_valid(a) or not is_instance_valid(b):
		return false
	return _find_link((a as Node).get_path(), (b as Node).get_path()) >= 0


## Water reaches [param node] (a water port) from a powered pump through
## pipes that are all joined.
func is_water_flowing(node: Node) -> bool:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return false
	return _wet.has(node.get_path())


## The pump outlet ([member CircuitNode.water_source]) whose water reaches
## [param node] (the first one the flood came from), or null when dry. The
## host drains that pump's tank as the node's sprinkler pours.
func water_source_of(node: Node) -> CircuitNode:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return null
	var row: Variant = _wet.get(node.get_path())
	if row == null or (row as Array).size() < 3:
		return null
	return get_node_or_null(row[2]) as CircuitNode


## A pump's tank ran dry or got water again (`has_water()` flipped), on any
## peer: the water floods again from the pumps that have some.
func refresh_water() -> void:
	if is_inside_tree() and not _links.is_empty():
		_recompute_power()


## The run being made is a water pipe (from a water port).
func linking_water() -> bool:
	var node := linking_from()
	return node != null and node.is_water()


func is_powered(node: Node) -> bool:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return false
	if node is CircuitNode and (node as CircuitNode).is_source():
		return true
	return bool(_powered.get(node.get_path(), false))


## A fuse box was built ([method CircuitNode.is_source]). Saved or synced links
## may already end on it (a client gets the links before a bought flat's box),
## so its cables are drawn and the power filled once, next frame, however many
## boxes came in that frame.
func source_added() -> void:
	if _source_queued:
		return
	_source_queued = true
	_flush_sources.call_deferred()


## A circuit node entered the tree (not a fuse box). Links synced or loaded
## before it existed (a late joiner's sprinkler spawning after the circuit
## sync) are drawn and flooded once, next frame.
func node_added(node: Node) -> void:
	if _links.is_empty() or node == null or node.has_meta(&"build_ghost"):
		return
	if _find_link_involving(node.get_path()) >= 0:
		source_added()


func _flush_sources() -> void:
	_source_queued = false
	if not is_inside_tree():
		return
	_rebuild_all_meshes()
	_recompute_power()


func cancel_link() -> void:
	if _linking_from == null:
		return
	_linking_from = null
	_hide_ghost()
	set_process(false)
	UIManager.toast("Wiring stopped.", UIManager.ToastKind.INFO, 1.4)


func begin_link(node: CircuitNode) -> void:
	_linking_from = node
	set_process(true)


func player_has_wire(player: Node) -> bool:
	return wire_count(player) > 0


## Spans [param player]'s bag can still pay for (every [constant WIRE_ITEMS] unit).
func wire_count(player: Node) -> int:
	var inv := _bag_of(player)
	if inv == null:
		return 0
	var total := 0
	for id: StringName in WIRE_ITEMS:
		total += inv.count_of(id)
	return total


## Pipe spans [param player]'s bag can pay for ([param water]) or wire spans.
func span_count(player: Node, water: bool) -> int:
	if not water:
		return wire_count(player)
	var inv := _bag_of(player)
	if inv == null:
		return 0
	var total := 0
	for id: StringName in PIPE_ITEMS:
		total += inv.count_of(id)
	return total


## [param player] can start a run at [param node]: a pipe for a water port,
## a wire for everything else.
func has_span_for(node: CircuitNode, player: Node) -> bool:
	return node != null and span_count(player, node.is_water()) > 0


## Why [param player] can't run a span of that kind.
func no_span_text(player: Node, water: bool) -> String:
	return NO_PIPE_TEXT if water else no_wire_text(player)


## Why [param player] can't run a span: no wire in the bag.
func no_wire_text(_player: Node) -> String:
	return NO_WIRE_TEXT


static func _bag_of(player: Node) -> Inventory:
	if player == null or not is_instance_valid(player):
		return null
	return player.get("inventory") as Inventory


func handle_use(player: Node) -> bool:
	if player == null:
		return false
	var builder: Variant = player.get("builder")
	if builder != null and bool(builder.get("destroy_mode")):
		return false
	if not is_linking():
		var held := StringName(player.get("held_item_id"))
		if MoneyPrinterCatalog.is_printer(held):
			return false
	var node := resolve_circuit_for_player(player, is_linking())
	if node == null:
		return _try_pin(player) if is_linking() else false
	if is_linking() and Time.get_ticks_msec() < _pin_wait_until:
		return true
	return handle_plug(node, player)


func handle_alt_use(player: Node) -> bool:
	if is_linking():
		cancel_link()
		return true
	var node := resolve_circuit_for_player(player, false)
	if node == null:
		return false
	request_unplug(node, player)
	return true


## RMB would unplug something: a cable is being run, or the circuit node under
## [param player]'s aim has one. RMB pick-up of small gear waits for that
## ([method BuildController.try_quick_pickup]): first RMB unplugs, the next one
## picks it up.
func alt_would_unplug(player: Node) -> bool:
	if is_linking():
		return true
	var node := resolve_circuit_for_player(player, false)
	return node != null and node.is_inside_tree() and _find_link_involving(node.get_path()) >= 0


func would_consume_alt(player: Node) -> bool:
	if is_linking():
		return true
	return resolve_circuit_for_player(player, false) != null


func resolve_circuit_for_player(player: Node, wiring: bool) -> CircuitNode:
	return resolve_circuit(_aim_node(player), wiring, _prefers_water(player))


## On a machine with both ports (the water pump: `PowerInlet` and
## `WaterPort`), which one [param player] means: the run's own kind while
## running one, else the pipe while a pipe is in the hand or the bag holds
## pipes and no wire.
func _prefers_water(player: Node) -> bool:
	if is_linking():
		return linking_water()
	var inv := _bag_of(player)
	if inv == null:
		return false
	var held := inv.selected_item_id()
	if PIPE_ITEMS.has(held):
		return true
	if WIRE_ITEMS.has(held):
		return false
	return wire_count(player) == 0 and span_count(player, true) > 0


## [param host]'s own port of that kind: `WaterPort` or `PowerInlet`.
static func _port_child(host: Node, water: bool) -> CircuitNode:
	if host == null:
		return null
	return host.get_node_or_null(^"WaterPort" if water else ^"PowerInlet") as CircuitNode


func _aim_node(player: Node) -> Node:
	if player == null:
		return null
	var interaction: Variant = player.get("interaction")
	if interaction == null:
		return null
	var focused: Variant = interaction.get("focused")
	# Validity first: `is` on a freed focus (a job marker gone) is an error.
	if is_instance_valid(focused) and focused is Node:
		return focused as Node
	var ray: Variant = interaction.get("ray")
	if ray is RayCast3D and (ray as RayCast3D).is_colliding():
		var col: Variant = (ray as RayCast3D).get_collider()
		if col is Node:
			return col as Node
	return null


func resolve_circuit(hit: Variant, wiring: bool, water: bool = false) -> CircuitNode:
	if hit == null or not is_instance_valid(hit):
		return null
	var printer := MoneyPrinterCatalog.printer_from_collider(hit)
	if printer != null:
		if not wiring:
			return null
		var host: Variant = printer.get("rack")
		if host is Node:
			return (host as Node).get_node_or_null("PowerInlet") as CircuitNode
		return null
	var n: Node = hit as Node
	while n != null:
		if n is CircuitNode:
			var found := n as CircuitNode
			# The pump's other port when the run (or the bag) is the other kind.
			if found.is_water() != water:
				var other := _port_child(found.get_parent(), water)
				if other != null:
					return other
			return found
		n = n.get_parent()
	n = hit as Node
	while n != null:
		var port := _port_child(n, water)
		if port == null:
			port = _port_child(n, not water)
		if port != null:
			return port
		n = n.get_parent()
	return null


func handle_inspect(node: CircuitNode, player: Node) -> bool:
	if node == null or player == null:
		return false
	if node.kind == &"switch":
		node.request_toggle()
		return true
	if node.shows_voltage():
		_open_voltage_for(node, player)
		return true
	return false


func handle_plug(node: CircuitNode, player: Node) -> bool:
	if node == null or player == null:
		return false
	if is_linking():
		if node == _linking_from:
			cancel_link()
			return true
		if node.is_water() != _linking_from.is_water():
			UIManager.toast(MIXED_TEXT, UIManager.ToastKind.WARN)
			return true
		request_link(_linking_from, node, player)
		_linking_from = null
		_hide_ghost()
		set_process(false)
		return true
	# A full device first: that it is full, never that a wire is missing.
	if not node.has_free_port():
		UIManager.toast(node.full_text(), UIManager.ToastKind.WARN)
		return true
	if not has_span_for(node, player):
		UIManager.toast(no_span_text(player, node.is_water()), UIManager.ToastKind.WARN)
		return true
	begin_link(node)
	return true


func handle_interact(node: CircuitNode, player: Node) -> bool:
	return handle_inspect(node, player)


func _open_voltage_for(node: CircuitNode, player: Node) -> void:
	var p := player as Player
	if p == null:
		return
	if p.is_local:
		_open_voltage(node)
		return
	if NetUtil.is_server(self) and p.peer_id > 0:
		_rpc_open_voltage.rpc_id(p.peer_id, node.get_path())


@rpc("authority", "call_remote", "reliable")
func _rpc_open_voltage(path: NodePath) -> void:
	if not NetUtil.from_server(self):
		return
	var node := get_node_or_null(path) as CircuitNode
	if node != null:
		_open_voltage(node)


func _open_voltage(node: CircuitNode) -> void:
	var window := UIManager.find_window(&"fuse_box")
	if window == null:
		var live := is_powered(node)
		UIManager.toast(
			"%s: %s" % [node.display_label(), "voltage" if live else "no voltage"],
			UIManager.ToastKind.GOOD if live else UIManager.ToastKind.WARN, 2.2)
		return
	if window.has_method("bind_box"):
		window.call("bind_box", node)
	UIManager.open(&"fuse_box")


## Watt draw on [param origin]'s line: `used`, `peak` (every rack shelf full
## of big printers, the graphs' full scale; not a limit), `racks`, `live`.
func load_stats(origin: Node) -> Dictionary:
	var used := 0
	var peak := 0
	var racks := 0
	if origin == null or not is_instance_valid(origin) or not is_inside_tree():
		return {"used": 0, "peak": 0, "racks": 0, "live": false}
	var start := origin as CircuitNode
	if start == null:
		return {"used": 0, "peak": 0, "racks": 0, "live": false}
	var seen: Dictionary = {}
	var queue: Array[CircuitNode] = [start]
	while not queue.is_empty():
		var cur: CircuitNode = queue.pop_back()
		if cur == null or not is_instance_valid(cur):
			continue
		var path := cur.get_path()
		if seen.has(path):
			continue
		seen[path] = true
		if cur.kind == &"load":
			var host := cur.get_parent()
			if host != null and host.has_method("watt_usage"):
				used += int(host.call("watt_usage"))
				if host.has_method("watt_peak"):
					peak += int(host.call("watt_peak"))
				if host is MoneyPrinterRack:
					racks += 1
		for other: CircuitNode in neighbors_of(cur):
			queue.append(other)
	return {
		"used": used,
		"peak": peak,
		"racks": racks,
		"live": is_powered(start),
	}


func request_unplug(node: CircuitNode, player: Node = null) -> void:
	if node == null:
		return
	if NetUtil.is_server(self):
		_server_unplug(node.get_path(), _peer_of(player))
	else:
		_rpc_request_unplug.rpc_id(1, node.get_path())


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_unplug(path: NodePath) -> void:
	if multiplayer.is_server():
		var sender := multiplayer.get_remote_sender_id()
		if _sender_at(sender, get_node_or_null(path) as CircuitNode, RPC_REACH):
			_server_unplug(path, sender)


## A client's request counts within this of the socket it names (the prompt
## reaches a few metres; slack for lag).
const RPC_REACH := 8.0


## Server: peer [param peer]'s body is alive within [param reach] of
## [param node]'s port. A client's link, unplug and breaker requests named any
## socket on the map.
func _sender_at(peer: int, node: CircuitNode, reach: float) -> bool:
	if node == null or not node.is_inside_tree():
		return false
	var player := NetUtil.player_for_peer(peer)
	return player != null and not player.is_dead() \
		and player.global_position.distance_to(node.port_point()) <= reach


func _server_unplug(path: NodePath, peer: int = 1) -> void:
	var node := get_node_or_null(path) as CircuitNode
	if node == null:
		return
	var index := _find_link_involving(path)
	if index < 0:
		_tell(peer, "Nothing plugged into this %s." % node.display_label().to_lower())
		return
	var spent := _link_spends_wire(_links[index])
	var pipe := _is_pipe(_links[index])
	Sfx.play_at(&"ui_click", node, -10.0)
	_remove_link_at(index, true)
	if spent:
		_give_spans(peer, 1, pipe)
	_tell(peer, "Unplugged.")


func _find_link_involving(path: NodePath) -> int:
	var found := -1
	for i in _links.size():
		var link: Dictionary = _links[i]
		if link["a"] == path or link["b"] == path:
			found = i
	return found


func request_link(a: CircuitNode, b: CircuitNode, player: Node = null) -> void:
	if a == null or b == null:
		return
	if NetUtil.is_server(self):
		_server_link(a.get_path(), b.get_path(), _peer_of(player))
	else:
		_rpc_request_link.rpc_id(1, a.get_path(), b.get_path())


func drop_node(node: Node) -> void:
	if node == null:
		return
	if linking_from() == node:
		cancel_link()
	if not NetUtil.is_server(self):
		return
	var path := node.get_path()
	var stale: Array[int] = []
	for i in _links.size():
		var link: Dictionary = _links[i]
		if link["a"] == path or link["b"] == path:
			stale.append(i)
	for i in range(stale.size() - 1, -1, -1):
		_remove_link_at(stale[i], true)


func neighbors_of(node: Node) -> Array[CircuitNode]:
	var out: Array[CircuitNode] = []
	if node == null or not is_inside_tree() or not node.is_inside_tree():
		return out
	var path := node.get_path()
	for link: Dictionary in _links:
		var other: NodePath = link["b"] if link["a"] == path else (
			link["a"] if link["b"] == path else NodePath())
		if other.is_empty():
			continue
		var found := get_node_or_null(other) as CircuitNode
		if found != null:
			out.append(found)
	return out


func reaches(from: Variant, to: Variant) -> bool:
	if not (from is Node) or not (to is Node):
		return false
	if not is_instance_valid(from) or not is_instance_valid(to):
		return false
	if from == to:
		return true
	var seen: Dictionary = {}
	var queue: Array[CircuitNode] = []
	var start := from as CircuitNode
	if start == null:
		return false
	queue.append(start)
	seen[start.get_path()] = true
	while not queue.is_empty():
		var node: CircuitNode = queue.pop_front()
		if node == to:
			return true
		for next: CircuitNode in neighbors_of(node):
			var path := next.get_path()
			if seen.has(path):
				continue
			seen[path] = true
			queue.append(next)
	return false


func _process(_delta: float) -> void:
	if not is_linking():
		_hide_ghost()
		set_process(false)
		return
	if not UIManager.gameplay_has_focus():
		cancel_link()
		return
	_update_ghost()


func _update_ghost() -> void:
	var from := linking_from()
	if from == null:
		return
	var player := UIManager.local_player as Player
	var dest := from.port_point() + from.global_basis.z * 0.4
	var to_pin := false
	if player != null and player.camera != null:
		var cam: Camera3D = player.camera
		var other := resolve_circuit(_aim_node(player), true, from.is_water())
		var spot := pin_spot(player) if other == null and not from.is_water() else {}
		if other != null and other != from:
			dest = other.port_point()
		elif spot.has("position"):
			dest = (spot["position"] as Vector3) + (spot["normal"] as Vector3) * PIN_LIFT
			to_pin = true
		else:
			dest = cam.global_position + (-cam.global_transform.basis.z) * 2.2
			dest.y = maxf(dest.y, 0.08)
	_ensure_ghost()
	var start := from.port_point()
	var sag := _pin_sag(start.distance_to(dest)) if to_pin or from.kind == &"pin" \
		else _pipe_sag(start.distance_to(dest)) if from.is_water() \
		else _device_sag(start.distance_to(dest))
	_ghost.mesh = _tube_mesh(_to_parent_all(_cable_points(start, dest, sag)),
		PIPE_RADIUS if from.is_water() else CABLE_RADIUS)
	_ghost.material_override = _ghost_material()
	_ghost.visible = true
	_ghost.extra_cull_margin = 4.0


func _ensure_ghost() -> void:
	if is_instance_valid(_ghost):
		return
	_ghost = MeshInstance3D.new()
	_ghost.name = "WireGhost"
	_ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var parent := _cables_parent()
	if parent != null:
		parent.add_child(_ghost)
	else:
		add_child(_ghost)


func _hide_ghost() -> void:
	if is_instance_valid(_ghost):
		_ghost.visible = false


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_link(a: NodePath, b: NodePath) -> void:
	if multiplayer.is_server():
		# The wire is carried from one end to the other: the sender stands at
		# one of them (the other is at most MAX_RANGE away, checked below).
		var sender := multiplayer.get_remote_sender_id()
		if _sender_at(sender, get_node_or_null(a) as CircuitNode, RPC_REACH) \
				or _sender_at(sender, get_node_or_null(b) as CircuitNode, RPC_REACH):
			_server_link(a, b, sender)


func _server_link(a: NodePath, b: NodePath, peer: int = 1) -> void:
	var na := get_node_or_null(a) as CircuitNode
	var nb := get_node_or_null(b) as CircuitNode
	if na == null or nb == null or na == nb:
		return
	if na.has_meta(&"build_ghost") or nb.has_meta(&"build_ghost"):
		return
	if na.port_point().distance_to(nb.port_point()) > MAX_RANGE:
		_tell(peer, "Too far to stretch a wire.")
		return
	var existing := _find_link(a, b)
	if existing >= 0:
		_tell(peer, "Already plugged.")
		return
	# Refusals in order: reach, already joined, a full end (the device it
	# ends on named first), then the wire in the bag.
	if not nb.has_free_port() or not na.has_free_port():
		_tell(peer, (nb if not nb.has_free_port() else na).full_text())
		return
	var water := na.is_water()
	if water != nb.is_water():
		_tell(peer, MIXED_TEXT)
		return
	var uses_item := water or (na.kind != &"wire" and nb.kind != &"wire")
	if uses_item and not _take_span(peer, water):
		_tell(peer, no_span_text(_player_for(peer), water))
		return
	_links.append({"a": a, "b": b})
	_rebuild_cable(_links.back())
	_recompute_power()
	_broadcast_links()
	Sfx.play_at(&"ui_click", na, -10.0)
	_tell(peer, "Plugged in.")


func _peer_of(player: Node) -> int:
	if player != null:
		var id := int(player.get("peer_id"))
		if id > 0:
			return id
	var local := UIManager.local_player as Player
	if local != null:
		return local.peer_id
	return 1


func _player_for(peer: int) -> Player:
	var found := NetUtil.player_for_peer(peer)
	if found != null:
		return found
	# Only the host's own requests fall back to its local body. A client whose
	# body is missing (respawning, just left) used to spend the host's wire
	# and be range-checked from where the host stood.
	if peer > NetUtil.SERVER_ID:
		return null
	return UIManager.local_player as Player


func _take_wire(peer: int) -> bool:
	return _take_span(peer, false)


## Host: one span's item out of [param peer]'s bag: a pipe ([param water]) or
## a wire, in [constant PIPE_ITEMS] / [constant WIRE_ITEMS] order.
func _take_span(peer: int, water: bool) -> bool:
	var player := _player_for(peer)
	if player == null or player.inventory == null:
		return false
	for id: StringName in (PIPE_ITEMS if water else WIRE_ITEMS):
		if player.inventory.count_of(id) > 0:
			return player.inventory.remove(id, 1)
	return false


## Host: [param count] wires back into [param peer]'s bag; what does not fit
## drops at their feet.
func _give_wires(peer: int, count: int) -> void:
	_give_spans(peer, count, false)


## Host: [param count] span items back to [param peer]: water pipes
## ([param water]) or plain wires. What does not fit drops at their feet.
func _give_spans(peer: int, count: int, water: bool) -> void:
	var player := _player_for(peer)
	if count <= 0 or player == null or player.inventory == null:
		return
	var id: StringName = PIPE_ITEMS[0] if water else &"circuit_wire"
	var leftover := player.inventory.add(id, count)
	if leftover > 0:
		# At their feet, and they hear the bag was full.
		WorldRuntime.drop_for(player, id, leftover, player.global_position + Vector3.UP * 0.5)


## The link joins two water ports: a pipe, not a cable.
func _is_pipe(link: Dictionary) -> bool:
	for end: String in ["a", "b"]:
		var node := get_node_or_null(link[end]) as CircuitNode
		if node != null:
			return node.is_water()
	return false


## The span cost a wire (or pipe) from the bag (a cable to an old placed wire spool did not).
func _link_spends_wire(link: Dictionary) -> bool:
	for end: String in ["a", "b"]:
		var node := get_node_or_null(link[end]) as CircuitNode
		if node != null and node.kind == &"wire":
			return false
	return true


func _find_link(a: NodePath, b: NodePath) -> int:
	for i in _links.size():
		var link: Dictionary = _links[i]
		if (link["a"] == a and link["b"] == b) or (link["a"] == b and link["b"] == a):
			return i
	return -1


func _remove_link_at(index: int, broadcast: bool) -> void:
	if index < 0 or index >= _links.size():
		return
	var link: Dictionary = _links[index]
	var key := _link_key(link)
	if _meshes.has(key):
		var mesh: MeshInstance3D = _meshes[key]
		if is_instance_valid(mesh):
			mesh.queue_free()
		_meshes.erase(key)
	_points.erase(key)
	_lengths.erase(key)
	_links.remove_at(index)
	if NetUtil.is_server(self):
		_prune_pins()
	_recompute_power()
	if broadcast:
		_broadcast_links()


## A placed prop moved in build mode ([method WorldRuntime.move_placed]): the
## cables of the circuit nodes on it follow it. Links are paths, so they hold.
func node_moved(root: Node) -> void:
	if root == null or _links.is_empty():
		return
	var moved := false
	for link: Dictionary in _links:
		for end: String in ["a", "b"]:
			var node := get_node_or_null(link[end]) as Node
			if node != null and (node == root or root.is_ancestor_of(node)):
				_rebuild_cable(link)
				moved = true
				break
	if moved:
		_recompute_power()


func _rebuild_all_meshes() -> void:
	for key: Variant in _meshes:
		var mesh: MeshInstance3D = _meshes[key]
		if is_instance_valid(mesh):
			mesh.queue_free()
	_meshes.clear()
	_points.clear()
	_lengths.clear()
	for link: Dictionary in _links:
		_rebuild_cable(link)
	_apply_power_visuals()


func _rebuild_cable(link: Dictionary) -> void:
	var na := get_node_or_null(link["a"]) as CircuitNode
	var nb := get_node_or_null(link["b"]) as CircuitNode
	if na == null or nb == null:
		return
	var key := _link_key(link)
	var mesh: MeshInstance3D = _meshes.get(key)
	if mesh == null or not is_instance_valid(mesh):
		mesh = MeshInstance3D.new()
		mesh.name = "Pipe" if na.is_water() else "Cable"  # NO_TRANSLATE
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mesh.material_override = _pipe_material() if na.is_water() else _cable_material()
		var parent := _cables_parent()
		if parent != null:
			parent.add_child(mesh)
		else:
			add_child(mesh)
		_meshes[key] = mesh
	var from := na.port_point()
	var to := nb.port_point()
	var points := _cable_points(from, to, _sag_for(na, nb, from.distance_to(to)))
	_points[key] = points
	_lengths[key] = _arc_length(points)
	mesh.mesh = _tube_mesh(_to_parent_all(points), PIPE_RADIUS if na.is_water() else CABLE_RADIUS)
	mesh.extra_cull_margin = 4.0
	_apply_cable_state(mesh, link)


## Power floods out of every fuse box along the cables (an open switch stops
## it). Each live node also learns how many metres of cable lie between it and
## its fuse box, so the streak in the cables runs on from span to span.
func _recompute_power() -> void:
	_powered.clear()
	_pulse.clear()
	_wet.clear()
	if not is_inside_tree():
		return
	var edges: Dictionary = {}   # NodePath -> [[other NodePath, metres], ...]
	var pipes: Dictionary = {}   # the same, along water pipes only
	for link: Dictionary in _links:
		var metres := float(_lengths.get(_link_key(link), 0.0))
		var into: Dictionary = pipes if _is_pipe(link) else edges
		(into.get_or_add(link["a"], []) as Array).append([link["b"], metres])
		(into.get_or_add(link["b"], []) as Array).append([link["a"], metres])
	var queue: Array[NodePath] = []
	for node: Node in get_tree().get_nodes_in_group(GROUP):
		var circuit := node as CircuitNode
		if circuit == null or not circuit.is_inside_tree():
			continue
		if circuit.is_source():
			var path := circuit.get_path()
			queue.append(path)
			_powered[path] = true
			_pulse[path] = [0.0, _phase_of(path)]
	var i := 0
	while i < queue.size():
		var cur: NodePath = queue[i]
		i += 1
		var here: Array = _pulse[cur]
		for edge: Array in edges.get(cur, []):
			var other_path: NodePath = edge[0]
			if _powered.has(other_path):
				continue
			var other := get_node_or_null(other_path) as CircuitNode
			# A fixture halfway out of the tree (its kit is being freed).
			if other == null or not other.is_inside_tree():
				continue
			if other.kind == &"switch" and not other.switch_on:
				continue
			_powered[other_path] = true
			_pulse[other_path] = [float(here[0]) + float(edge[1]), here[1]]
			queue.append(other_path)
	_recompute_water(pipes)
	_apply_power_visuals()


## Water floods out of every pump outlet whose machine is live and has water
## in its tank, along pipes only: a sprinkler is wet when every pipe back to a
## running pump with water is joined.
func _recompute_water(pipes: Dictionary) -> void:
	if pipes.is_empty():
		return
	var queue: Array[NodePath] = []
	for node: Node in get_tree().get_nodes_in_group(GROUP):
		var port := node as CircuitNode
		if port == null or not port.water_source or not port.is_inside_tree():
			continue
		var inlet := _port_child(port.get_parent(), false)
		if inlet == null or not _powered.has(inlet.get_path()):
			continue
		# An empty tank pushes nothing out (the water pump).
		var machine := port.get_parent()
		if machine.has_method(&"has_water") and not bool(machine.call(&"has_water")):
			continue
		var path := port.get_path()
		queue.append(path)
		_wet[path] = [0.0, _phase_of(path), path]
	var i := 0
	while i < queue.size():
		var cur: NodePath = queue[i]
		i += 1
		var here: Array = _wet[cur]
		for edge: Array in pipes.get(cur, []):
			var other_path: NodePath = edge[0]
			if _wet.has(other_path):
				continue
			var other := get_node_or_null(other_path) as CircuitNode
			if other == null or not other.is_inside_tree():
				continue
			_wet[other_path] = [float(here[0]) + float(edge[1]), here[1], here[2]]
			queue.append(other_path)


func _apply_power_visuals() -> void:
	if not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(GROUP):
		var circuit := node as CircuitNode
		if circuit == null:
			continue
		if circuit.is_water():
			var wet := _wet.has(circuit.get_path())
			if wet != circuit.wet:
				circuit.apply_water(wet)
		else:
			circuit.apply_power(bool(_powered.get(circuit.get_path(), false)))
	for link: Dictionary in _links:
		var mesh: MeshInstance3D = _meshes.get(_link_key(link))
		if mesh != null and is_instance_valid(mesh):
			_apply_cable_state(mesh, link)


## The cable's instance uniforms ([constant CABLE_SHADER]): live, where along
## its run from the fuse box it starts, which end faces the box, the box's beat.
func _apply_cable_state(mesh: MeshInstance3D, link: Dictionary) -> void:
	# A pipe's streak is the water, from its pump on.
	var flow := _wet if _is_pipe(link) else _pulse
	var pa: Variant = flow.get(link["a"])
	var pb: Variant = flow.get(link["b"])
	var from_m := 0.0
	var flip := 0.0
	var phase := 0.0
	if pa != null and (pb == null or float(pa[0]) <= float(pb[0])):
		from_m = float(pa[0])
		phase = float(pa[1])
	elif pb != null:
		from_m = float(pb[0])
		phase = float(pb[1])
		flip = 1.0
	mesh.set_instance_shader_parameter(&"live", 1.0 if pa != null or pb != null else 0.0)
	mesh.set_instance_shader_parameter(&"from_m", from_m)
	mesh.set_instance_shader_parameter(&"flip", flip)
	mesh.set_instance_shader_parameter(&"phase", phase)


## Each fuse box pulses on its own beat (the same on every peer).
func _phase_of(path: NodePath) -> float:
	return float(absi(hash(String(path))) % 1000) / 1000.0


func _broadcast_links() -> void:
	if not _has_remote_peers():
		return
	_rpc_full_sync.rpc(_pack_links())


func _on_peer_ready(peer_id: int) -> void:
	if not NetUtil.is_server(self) or peer_id <= 1:
		return
	_rpc_full_sync.rpc_id(peer_id, _pack_links())


func _pack_links() -> Array:
	var packed: Array = []
	for link: Dictionary in _links:
		packed.append([String(link["a"]), String(link["b"])])
	var switches: Array = []
	if is_inside_tree():
		for node: Node in get_tree().get_nodes_in_group(GROUP):
			var circuit := node as CircuitNode
			if circuit != null and circuit.kind == &"switch":
				switches.append([String(circuit.get_path()), circuit.switch_on])
	var pins: Array = []
	for pin_name: String in _pins:
		var row: Array = _pins[pin_name]
		pins.append([pin_name, row[0], row[1]])
	return [packed, switches, pins]


@rpc("authority", "call_remote", "reliable")
func _rpc_full_sync(payload: Array) -> void:
	if NetUtil.is_server(self):
		return
	apply_full_sync(payload)


## A client takes the host's whole circuit ([method _pack_links]): clips,
## links (wires and pipes), switches; then draws and floods power and water
## itself. Smoke runs it on the host as a client stand-in.
func apply_full_sync(payload: Array) -> void:
	if payload.size() < 2:
		return
	# Clips first: links may end on them.
	_sync_pins(payload[2] if payload.size() > 2 else [])
	_links.clear()
	for entry: Variant in payload[0]:
		var pair: Array = entry
		if pair.size() < 2:
			continue
		_links.append({"a": NodePath(String(pair[0])), "b": NodePath(String(pair[1]))})
	for entry: Variant in payload[1]:
		var row: Array = entry
		if row.size() < 2:
			continue
		var circuit := get_node_or_null(NodePath(String(row[0]))) as CircuitNode
		if circuit != null:
			circuit.apply_switch(bool(row[1]))
	_rebuild_all_meshes()
	_recompute_power()


func notify_switch_changed() -> void:
	if NetUtil.is_server(self):
		_recompute_power()
		_broadcast_links()


func _cables_parent() -> Node:
	if WorldRuntime.current != null:
		var holder := WorldRuntime.current.get_node_or_null(CABLES_NAME)
		if holder == null:
			holder = Node3D.new()
			holder.name = CABLES_NAME
			WorldRuntime.current.add_child(holder)
		return holder
	return self


func _to_parent_all(points: PackedVector3Array) -> PackedVector3Array:
	var parent := _cables_parent() as Node3D
	if parent == null:
		return points
	var inv := parent.global_transform.affine_inverse()
	var out := PackedVector3Array()
	out.resize(points.size())
	for i in points.size():
		out[i] = inv * points[i]
	return out


func _link_key(link: Dictionary) -> String:
	var a := String(link["a"])
	var b := String(link["b"])
	return a + "|" + b if a < b else b + "|" + a


## Slack in a cable from [param dist] metres apart: device to device it hangs,
## from or to a clip it runs nearly taut along the wall or ceiling; a water
## pipe keeps a shallow arch.
func _sag_for(a: CircuitNode, b: CircuitNode, dist: float) -> float:
	if a.kind == &"pin" or b.kind == &"pin":
		return _pin_sag(dist)
	if a.is_water():
		return _pipe_sag(dist)
	return _device_sag(dist)


func _device_sag(dist: float) -> float:
	return minf(dist * 0.16, 0.55)


func _pin_sag(dist: float) -> float:
	return minf(dist * 0.02, 0.05)


## A hose is stiffer than a wire: a shallow arch, not a droop.
func _pipe_sag(dist: float) -> float:
	return minf(dist * 0.05, 0.18)


## The cable's centre line from [param from] to [param to] (global), hanging
## [param sag] metres at the middle.
func _cable_points(from: Vector3, to: Vector3, sag: float) -> PackedVector3Array:
	const SEGS := 8
	if from.distance_to(to) < 0.02:
		to = from + Vector3(0.0, 0.12, 0.0)
	var points := PackedVector3Array()
	for i in SEGS + 1:
		var t := float(i) / float(SEGS)
		var p := from.lerp(to, t)
		p.y -= sag * 4.0 * t * (1.0 - t)
		points.append(p)
	return points


func _arc_length(points: PackedVector3Array) -> float:
	var total := 0.0
	for i in range(1, points.size()):
		total += points[i].distance_to(points[i - 1])
	return total


## A six-sided tube along [param points]: radial normals, UV2.x the metres from
## the first point, UV2.y the whole length ([constant CABLE_SHADER]).
func _tube_mesh(points: PackedVector3Array, radius: float = CABLE_RADIUS) -> ArrayMesh:
	const SIDES := 6
	var total := _arc_length(points)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var indices := PackedInt32Array()
	var along := 0.0
	for i in points.size():
		if i > 0:
			along += points[i].distance_to(points[i - 1])
		var tangent := Vector3.FORWARD
		if i < points.size() - 1:
			tangent = points[i + 1] - points[i]
		elif i > 0:
			tangent = points[i] - points[i - 1]
		if tangent.length_squared() < 0.0001:
			tangent = Vector3.UP
		tangent = tangent.normalized()
		var side := tangent.cross(Vector3.UP)
		if side.length_squared() < 0.0001:
			side = tangent.cross(Vector3.RIGHT)
		side = side.normalized()
		var binorm := tangent.cross(side).normalized()
		var v := float(i) / float(maxi(points.size() - 1, 1))
		for s in SIDES:
			var ang := TAU * float(s) / float(SIDES)
			var offset := (side * cos(ang) + binorm * sin(ang)) * radius
			verts.append(points[i] + offset)
			norms.append(offset.normalized())
			uvs.append(Vector2(float(s) / float(SIDES), v))
			uv2s.append(Vector2(along, total))
		if i > 0:
			var prev := (i - 1) * SIDES
			var cur := i * SIDES
			for s in SIDES:
				var n := (s + 1) % SIDES
				indices.append_array([
					prev + s, cur + s, prev + n,
					cur + s, cur + n, prev + n,
				])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## The one cable material: black, the live streak from instance uniforms.
func _cable_material() -> ShaderMaterial:
	if _cable_mat == null:
		_cable_mat = ShaderMaterial.new()
		_cable_mat.shader = CABLE_SHADER
		_cable_mat.set_shader_parameter(&"wire_color", WIRE_COLOR)
	return _cable_mat


## The one pipe material: the cable shader in dark grey, a pale blue streak
## while water flows.
func _pipe_material() -> ShaderMaterial:
	if _pipe_mat == null:
		_pipe_mat = ShaderMaterial.new()
		_pipe_mat.shader = CABLE_SHADER
		_pipe_mat.set_shader_parameter(&"wire_color", PIPE_COLOR)
		_pipe_mat.set_shader_parameter(&"pulse_color", PIPE_FLOW_COLOR)
		_pipe_mat.set_shader_parameter(&"pulse_energy", 1.4)
		_pipe_mat.set_shader_parameter(&"period", 2.5)
		_pipe_mat.set_shader_parameter(&"speed", 2.2)
		_pipe_mat.set_shader_parameter(&"pulse_len", 0.5)
	return _pipe_mat


func _ghost_material() -> Material:
	if _ghost_mat == null:
		_ghost_mat = StandardMaterial3D.new()
		_ghost_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_ghost_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_ghost_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_ghost_mat.albedo_color = Color(0.98, 0.82, 0.32, 0.7)
	return _ghost_mat


# --------------------------------------------------------------------------
# Wall and ceiling clips
# --------------------------------------------------------------------------

## A wall (steep) or a ceiling (facing down) can take a clip; floors cannot.
static func is_pin_normal(normal: Vector3) -> bool:
	return absf(normal.y) < 0.5 or normal.y < -0.6


## Static map surface a clip may hold on: World layer, not furniture, not a
## moving door.
static func is_pin_surface(collider: Variant) -> bool:
	if not (collider is Node) or not is_instance_valid(collider):
		return false
	if collider is AnimatableBody3D or collider is RigidBody3D:
		return false
	return BuildController.is_ground(collider as Node)


## While running a cable: the wall or ceiling spot under [param player]'s aim
## that LMB would clip it to. {} when the aim hits nothing in reach;
## `why` set when it hits something a clip can't go on.
func pin_spot(player: Player) -> Dictionary:
	if player == null or not player.is_inside_tree():
		return {}
	var from := player.aim_origin()
	var query := PhysicsRayQueryParameters3D.create(from, from + player.aim_direction() * PIN_REACH, 1 | 16)
	query.exclude = [player.get_rid()]
	var hit := player.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return {}
	var normal := (hit["normal"] as Vector3).normalized()
	if not is_pin_surface(hit.get("collider")) or not is_pin_normal(normal):
		return {"why": PIN_SURFACE_TEXT}
	var point: Vector3 = hit["position"]
	var start := linking_from()
	if start != null and start.port_point().distance_to(point + normal * PIN_LIFT) > MAX_RANGE:
		return {"why": "Too far to stretch a wire."}
	return {"position": point, "normal": normal}


## The wiring hint's LMB word: plug into the device under the aim, or clip.
func link_verb(player: Player) -> String:
	if linking_water() or resolve_circuit_for_player(player, true) != null:
		return "Plug in"
	return "Clip" if pin_spot(player).has("position") else "Plug in"


func _try_pin(player: Node) -> bool:
	var p := player as Player
	if p == null or not p.is_local:
		return false
	if Time.get_ticks_msec() < _pin_wait_until:
		return true
	var spot := pin_spot(p)
	if spot.is_empty():
		return false
	# Pipes run port to port: a wall or the ceiling won't hold one.
	if linking_water():
		UIManager.toast(PIPE_CLIP_TEXT, UIManager.ToastKind.WARN, 1.6)
		return true
	if spot.has("why"):
		UIManager.toast(String(spot["why"]), UIManager.ToastKind.WARN, 1.6)
		return true
	request_pin(linking_from(), spot["position"], spot["normal"], p)
	return true


## Clip the cable being run from [param from] to the wall or ceiling at
## [param point]. The host answers with the clip, and the run goes on from it.
func request_pin(from: CircuitNode, point: Vector3, normal: Vector3, player: Node = null) -> void:
	if from == null:
		return
	if NetUtil.is_server(self):
		var pin := _server_pin(from.get_path(), point, normal, _peer_of(player))
		if pin != null and is_linking():
			_linking_from = pin
		return
	_pin_wait_until = Time.get_ticks_msec() + 1500
	_rpc_request_pin.rpc_id(1, from.get_path(), point, normal)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_pin(from: NodePath, point: Vector3, normal: Vector3) -> void:
	if not multiplayer.is_server():
		return
	var peer := multiplayer.get_remote_sender_id()
	var pin := _server_pin(from, point, normal, peer)
	_rpc_pin_reply.rpc_id(peer, String(pin.get_path()) if pin != null else "")


## The host's answer to [method request_pin]: the new clip (already built here
## by the full sync sent before it) or "" when refused.
@rpc("authority", "call_remote", "reliable")
func _rpc_pin_reply(path: String) -> void:
	if not NetUtil.from_server(self):
		return
	_pin_wait_until = 0
	if path == "" or not is_linking():
		return
	var pin := get_node_or_null(NodePath(path)) as CircuitNode
	if pin != null:
		_linking_from = pin


## Host: a clip on the wall or ceiling at [param point] and the span to it from
## [param from_path] (one wire). Same reach and build zone rules as building.
## Returns the clip, null when refused (the player is told why).
func _server_pin(from_path: NodePath, point: Vector3, normal: Vector3, peer: int) -> CircuitNode:
	var from := get_node_or_null(from_path) as CircuitNode
	var player := _player_for(peer)
	if from == null or from.has_meta(&"build_ghost") or not from.is_inside_tree() or player == null:
		return null
	if from.is_water():
		_tell(peer, PIPE_CLIP_TEXT)
		return null
	if player.aim_origin().distance_to(point) > PIN_REACH + 1.5:
		return null
	var n := normal.normalized()
	# The client's spot, checked against the host's own map.
	var probe := PhysicsRayQueryParameters3D.create(point + n * 0.15, point - n * 0.15, 1)
	var hit := player.get_world_3d().direct_space_state.intersect_ray(probe)
	if hit.is_empty() or not is_pin_surface(hit.get("collider")) \
			or not is_pin_normal((hit["normal"] as Vector3).normalized()):
		_tell(peer, PIN_SURFACE_TEXT)
		return null
	point = hit["position"]
	n = (hit["normal"] as Vector3).normalized()
	if not ApartmentZone.contains_player(player) \
			or not ApartmentZone.allows_at(point + n * ZONE_PULL, player):
		_tell(peer, "Clip wires inside your own place.")
		return null
	if not from.has_free_port():
		_tell(peer, from.full_text())
		return null
	if from.port_point().distance_to(point + n * PIN_LIFT) > MAX_RANGE:
		_tell(peer, "Too far to stretch a wire.")
		return null
	if not _take_wire(peer):
		_tell(peer, no_wire_text(player))
		return null
	var pin_name := "%s%d" % [PIN_PREFIX, _next_pin]
	_next_pin += 1
	_pins[pin_name] = [point, n]
	var pin := _make_pin(pin_name, point, n)
	_links.append({"a": from_path, "b": pin.get_path()})
	_rebuild_cable(_links.back())
	_recompute_power()
	_broadcast_links()
	Sfx.play_at(&"ui_click", pin, -12.0)
	return pin


## Every clip, by name ([constant PIN_PREFIX]).
func pin_names() -> PackedStringArray:
	return PackedStringArray(_pins.keys())


func pin_node(pin_name: String) -> CircuitNode:
	var node: Variant = _pin_nodes.get(pin_name)
	return node as CircuitNode if node != null and is_instance_valid(node) else null


func _make_pin(pin_name: String, point: Vector3, normal: Vector3) -> CircuitNode:
	var old := pin_node(pin_name)
	if old != null:
		return old
	var parent := _cables_parent()
	var pin := CircuitNode.new()
	pin.name = pin_name
	pin.kind = &"pin"
	pin.port_count = 2
	pin.item_id = &""
	pin.world_fixture = true
	pin.port_path = NodePath()
	var xform := Transform3D(_pin_basis(normal), point)
	pin.transform = (parent as Node3D).global_transform.affine_inverse() * xform \
		if parent is Node3D else xform
	parent.add_child(pin)
	_pin_nodes[pin_name] = pin
	return pin


## +Y out of the surface.
static func _pin_basis(normal: Vector3) -> Basis:
	var up := normal.normalized()
	var x_axis := up.cross(Vector3.UP)
	if x_axis.length_squared() < 0.001:
		x_axis = up.cross(Vector3.RIGHT)
	x_axis = x_axis.normalized()
	return Basis(x_axis, up, x_axis.cross(up).normalized())


func _free_pin(pin_name: String) -> void:
	var node := pin_node(pin_name)
	if node != null and not node.is_queued_for_deletion():
		# Out of the tree now: a clip built again under this name this frame
		# (a reload) must not get a renamed path.
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.queue_free()
	_pins.erase(pin_name)
	_pin_nodes.erase(pin_name)


func _clear_pins() -> void:
	for pin_name: String in _pin_nodes.keys():
		_free_pin(pin_name)
	_pins.clear()
	_pin_nodes.clear()


## Host: a clip no span holds any more comes off.
func _prune_pins() -> void:
	for pin_name: String in _pins.keys():
		var node := pin_node(pin_name)
		if node == null or not node.is_inside_tree() \
				or _find_link_involving(node.get_path()) < 0:
			_free_pin(pin_name)


## Client: the host's clips ([method _pack_links]), built or freed to match.
func _sync_pins(rows: Variant) -> void:
	var want := {}
	if typeof(rows) == TYPE_ARRAY:
		for entry: Variant in rows:
			if typeof(entry) == TYPE_ARRAY and (entry as Array).size() >= 3:
				want[String(entry[0])] = entry
	for pin_name: String in _pins.keys():
		if not want.has(pin_name):
			_free_pin(pin_name)
	for pin_name: String in want:
		var row: Array = want[pin_name]
		if not (row[1] is Vector3) or not (row[2] is Vector3):
			continue
		_pins[pin_name] = [row[1], row[2]]
		_make_pin(pin_name, row[1], row[2])


# --------------------------------------------------------------------------
# Spans in destroy mode, refunds
# --------------------------------------------------------------------------

## The cable under the crosshair ray from [param origin] along [param dir]
## (within [param reach]), when nothing solid stands in front of it:
## {"a", "b" (link ends), "point" (on the cable)} or {}.
func span_on_aim(world: World3D, origin: Vector3, dir: Vector3, reach: float,
		exclude: Array[RID] = []) -> Dictionary:
	if _links.is_empty() or world == null:
		return {}
	var to := origin + dir.normalized() * reach
	var query := PhysicsRayQueryParameters3D.create(origin, to, 1 | 16)
	query.exclude = exclude
	var hit := world.direct_space_state.intersect_ray(query)
	var best_t := reach if hit.is_empty() \
		else origin.distance_to(hit["position"] as Vector3) + SPAN_SLACK
	var best := {}
	for link: Dictionary in _links:
		var points: PackedVector3Array = _points.get(_link_key(link), PackedVector3Array())
		for i in range(points.size() - 1):
			var pair := Geometry3D.get_closest_points_between_segments(origin, to, points[i], points[i + 1])
			if pair[0].distance_to(pair[1]) > SPAN_PICK:
				continue
			var t := origin.distance_to(pair[0])
			if t < best_t:
				best_t = t
				best = {"a": link["a"], "b": link["b"], "point": pair[1]}
	return best


## Destroy mode's aim marks the cable red ([constant CABLE_SHADER] highlight).
func set_span_highlight(a: NodePath, b: NodePath, on: bool) -> void:
	var mesh: MeshInstance3D = _meshes.get(_link_key({"a": a, "b": b}))
	if mesh != null and is_instance_valid(mesh):
		mesh.set_instance_shader_parameter(&"highlight", 1.0 if on else 0.0)


func has_link(a: NodePath, b: NodePath) -> bool:
	return _find_link(a, b) >= 0


## The point on the a-b cable nearest [param to] (the cable's middle when it has
## no line yet).
func span_point_near(a: NodePath, b: NodePath, to: Vector3) -> Vector3:
	var points: PackedVector3Array = _points.get(_link_key({"a": a, "b": b}), PackedVector3Array())
	if points.size() < 2:
		var na := get_node_or_null(a) as CircuitNode
		var nb := get_node_or_null(b) as CircuitNode
		if na != null and nb != null:
			return na.port_point().lerp(nb.port_point(), 0.5)
		return to
	var best := points[0]
	for i in range(points.size() - 1):
		var p := Geometry3D.get_closest_point_to_segment(to, points[i], points[i + 1])
		if p.distance_squared_to(to) < best.distance_squared_to(to):
			best = p
	return best


## Host, destroy mode: [param player] takes the a-b span off on its own and gets
## its wire back. Reach and build zone as for furniture. Clips left holding
## nothing go; the rest of the run stays. False when refused.
func server_cut(a: NodePath, b: NodePath, player: Player) -> bool:
	if not NetUtil.is_server(self) or player == null:
		return false
	var index := _find_link(a, b)
	if index < 0:
		return false
	var eye := player.aim_origin()
	var near := span_point_near(a, b, eye)
	if eye.distance_to(near) > BuildController.MAX_REACH + 2.0:
		return false
	var inward := (eye - near).normalized() * ZONE_PULL
	if not ApartmentZone.contains_player(player) \
			or not ApartmentZone.allows_at(near + inward, player):
		_tell(player.peer_id, "Destroy mode only works in your apartment.")
		return false
	var spent := _link_spends_wire(_links[index])
	var pipe := _is_pipe(_links[index])
	_remove_link_at(index, true)
	if spent:
		_give_spans(player.peer_id, 1, pipe)
	return true


## Host: [param root] (a rack, a grow light, any wired prop) is being taken down
## by [param peer] in build mode. Every span plugged into it comes off and its
## wire (or water pipe) goes back to that player (dropped at their feet when
## the bag is full). Spans further up the run, and their clips, stay. Returns
## the wires and pipes given.
func server_refund_links_of(root: Node, peer: int) -> int:
	if not NetUtil.is_server(self) or root == null or not is_instance_valid(root) or _links.is_empty():
		return 0
	var wires := 0
	var pipes := 0
	var removed := false
	for i in range(_links.size() - 1, -1, -1):
		var link: Dictionary = _links[i]
		var touches := false
		for end: String in ["a", "b"]:
			var node := get_node_or_null(link[end])
			if node != null and (node == root or root.is_ancestor_of(node)):
				touches = true
		if not touches:
			continue
		if _link_spends_wire(link):
			if _is_pipe(link):
				pipes += 1
			else:
				wires += 1
		_remove_link_at(i, false)
		removed = true
	if removed:
		_broadcast_links()
	_give_wires(peer, wires)
	_give_spans(peer, pipes, true)
	return wires + pipes


## Host: tell [param peer] (a toast on their screen).
func _tell(peer: int, text: String, kind: int = UIManager.ToastKind.INFO) -> void:
	if multiplayer.multiplayer_peer == null or peer <= 0 or peer == multiplayer.get_unique_id():
		UIManager.toast(text, kind as UIManager.ToastKind, 1.6)
		return
	if multiplayer.get_peers().has(peer):
		_rpc_tell.rpc_id(peer, text, kind)


@rpc("authority", "call_remote", "reliable")
func _rpc_tell(text: String, kind: int) -> void:
	if NetUtil.from_server(self):
		UIManager.toast(text, kind as UIManager.ToastKind, 1.6)


func _has_remote_peers() -> bool:
	return multiplayer.multiplayer_peer != null and is_inside_tree() \
		and not multiplayer.get_peers().is_empty()


func to_save_dict() -> Dictionary:
	var links: Array = []
	for link: Dictionary in _links:
		var a := get_node_or_null(link["a"])
		var b := get_node_or_null(link["b"])
		if a == null or b == null:
			continue
		links.append([_save_ref(a), _save_ref(b)])
	var switches := {}
	if is_inside_tree():
		for node: Node in get_tree().get_nodes_in_group(GROUP):
			var circuit := node as CircuitNode
			if circuit != null and circuit.kind == &"switch":
				switches[_save_ref(circuit)] = circuit.switch_on
	var pins: Array = []
	for pin_name: String in _pins:
		var row: Array = _pins[pin_name]
		var at: Vector3 = row[0]
		var n: Vector3 = row[1]
		pins.append([pin_name, [at.x, at.y, at.z], [n.x, n.y, n.z]])
	return {"links": links, "switches": switches, "pins": pins}


## Host, on load. [param pins]: the wall and ceiling clips (`[name, [x, y, z],
## [nx, ny, nz]]`), built before the links that end on them; saves from before
## clips have none.
func restore_named_links(links: Variant, switches: Variant, pins: Variant = []) -> void:
	_links.clear()
	_clear_pins()
	if typeof(pins) == TYPE_ARRAY:
		for entry: Variant in pins:
			if typeof(entry) != TYPE_ARRAY or (entry as Array).size() < 3:
				continue
			var pin_name := str(entry[0])
			var at := _saved_vec(entry[1])
			var n := _saved_vec(entry[2])
			if not pin_name.begins_with(PIN_PREFIX) or n.length_squared() < 0.5:
				continue
			_pins[pin_name] = [at, n.normalized()]
			_make_pin(pin_name, at, n.normalized())
			_next_pin = maxi(_next_pin, pin_name.trim_prefix(PIN_PREFIX).to_int() + 1)
	var dropped := 0
	if typeof(links) == TYPE_ARRAY:
		for entry: Variant in links:
			if typeof(entry) != TYPE_ARRAY or (entry as Array).size() < 2:
				continue
			var pair: Array = entry
			var ref_a := str(pair[0])
			var ref_b := str(pair[1])
			if is_removed_ref(ref_a) or is_removed_ref(ref_b):
				dropped += 1
				continue
			var a := _find_named(ref_a)
			var b := _find_named(ref_b)
			if a == null or b == null or a == b:
				continue
			_links.append({"a": a.get_path(), "b": b.get_path()})
	if typeof(switches) == TYPE_DICTIONARY:
		for key: Variant in switches:
			var circuit := _find_named(str(key)) as CircuitNode
			if circuit != null:
				circuit.apply_switch(bool(switches[key]))
	_prune_pins()
	_rebuild_all_meshes()
	_recompute_power()
	_broadcast_links()
	if dropped > 0:
		_refund_removed(dropped)


static func _saved_vec(value: Variant) -> Vector3:
	if typeof(value) == TYPE_ARRAY and (value as Array).size() >= 3:
		var row: Array = value
		return Vector3(float(row[0]), float(row[1]), float(row[2]))
	return Vector3.ZERO


## Old saves: a wire on a voltage converter or input fuse box (a flat's own
## `Owned_<id>/Power<n>/...`, a building's `StreetPower/...`, Kastel HQ's
## `FuseService2/...`). Those are gone: fuse boxes are live on their own.
## Also Kastel HQ's two live printer racks (`Gameplay/MoneyPrinterRackLarge`,
## `Gameplay/MoneyPrinterRackMedium2`), taken out in 0.14.9.
func is_removed_ref(ref: String) -> bool:
	if _removed_ref == null:
		_removed_ref = RegEx.create_from_string(
			"(^|/)(VoltageConverter|InputFuseBox)$|/Gameplay/MoneyPrinterRack(Large|Medium2)/PowerInlet$")
	return _removed_ref.search(ref) != null


## Host, on load: each dropped converter / input box / removed rack cable's
## wire goes back to the crew bank at its shelf price.
func _refund_removed(count: int) -> void:
	var cash := count * StoreCatalog.unit_price(&"circuit_wire")
	if NetUtil.is_server(self):
		GameState.bank_add(cash, false)
	print("[CircuitNet] old save: dropped %d wire(s) on removed fixtures, $%d to the bank" % [count, cash])


func _save_ref(node: Node) -> String:
	var world := WorldRuntime.current
	if world == null:
		return node.name
	if world.props_root != null and world.props_root.is_ancestor_of(node):
		return String(world.props_root.get_path_to(node))
	return String(world.get_path_to(node))


func _find_named(ref: String) -> Node:
	if ref.is_empty():
		return null
	var world := WorldRuntime.current
	if world != null:
		if world.props_root != null:
			var from_props := world.props_root.get_node_or_null(NodePath(ref))
			if from_props != null:
				return from_props
		var from_world := world.get_node_or_null(NodePath(ref))
		if from_world != null:
			return from_world
	if is_inside_tree() and not ref.contains("/") and not ref.contains(":"):
		return get_tree().root.find_child(ref, true, false)
	return null
