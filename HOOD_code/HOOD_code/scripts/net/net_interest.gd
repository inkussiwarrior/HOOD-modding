class_name NetInterest
extends Node

## Server-only interest management: which spawned NPCs and ambient traffic
## cars each client holds.
##
## Every NPC from the NPC spawner and every unclaimed traffic car from the prop
## spawner starts private ([member MultiplayerSynchronizer.public_visibility]
## off on its server-owned synchronizers). Each client gets the bodies near its
## own view point: a body comes in when the peer is within its cull range plus
## [constant IN_MARGIN], and leaves past its cull range plus
## [constant OUT_MARGIN]. Godot then spawns or frees the body on that peer and
## only syncs it while it is held, so a client's cost (and the host's encode
## for that client) follows what is near that client, not the whole map.
## Every body is looked at once per [constant TICK], a slice per physics frame.
## Ranges are scaled by the client's view distance setting (sent to the host,
## [method WorldRuntime.view_scale_of]), the same scale its NPC and car culls
## use.
##
## Kept on a peer whatever the distance ("forced"): an NPC the peer talks to,
## searches, drags, is suspected or reported by, fights, or is hunted by; a car
## the peer is lockpicking or that is chasing them. Replicated to everyone
## ("public"): a job's hit target (every peer pins it by name), anything with
## the `net_public` meta, and any car that stopped being ambient traffic
## (stolen, saved, driven, occupied, carrying props in its trunk or bay).
##
## Map-placed NPCs and cars (vendors, casino staff, homeless, parked cars: in
## the world scene on every peer, never spawned) follow the same rules through
## synchronizer visibility alone ([method adopt_placed]); a placed car is public
## only while occupied or carrying props. Godot never frees them, so a client's
## copy of one it does not hold is parked ([method apply_placed]: hidden, not
## processing, out of the physics space) instead of standing frozen where the
## real one was. When the peer gets it back the host sends what it missed with
## it ([method _placed_state]): the synced properties, ragdoll, hands up, guard
## pistol, pockets, car stereo and trunk contents. Both happen past the peer's
## own cull range, so nothing pops. A body the host frees (a placed corpse)
## is parked on every peer that held it.
##
## New bodies reach a peer nearest first, at most [constant SPAWN_BURST] at
## once, [constant SPAWN_PER_SEC] a second and one per physics frame, so
## walking or driving into a busy block never builds a crowd in one client
## frame.
##
## RPCs: Godot drops a broadcast rpc() on a body for peers that do not hold
## it. A broadcast on a node under a body (its pockets, prompt, trunk) goes
## through [method NetUtil.rpc_held]; an rpc_id() the server sends without the
## peer asking first checks [method NetUtil.can_see].
##
## Turn the whole system off with [constant ENABLED] (or --no-net-interest
## in a debug build): every body is public again, as before. [constant PLACED]
## (or --no-placed-interest) leaves only the placed bodies public.

## Kill switch. False: every NPC and car replicates to every peer.
const ENABLED := true
## Kill switch for the map-placed bodies alone. False: they stay public.
const PLACED := true
## Seconds to look at every body once.
const TICK := 0.25
## Metres past a body's cull range where it comes in for a peer, and where it
## leaves again (the gap keeps a peer walking the edge from churning it).
const IN_MARGIN := 20.0
const OUT_MARGIN := 30.0
## The peer's view point is also projected this many seconds ahead along its
## motion (at most LOOKAHEAD_MAX metres), so a car at speed meets the street
## already filled. Faster than TELEPORT_SPEED is a teleport, not motion.
const LOOKAHEAD := 1.0
const LOOKAHEAD_MAX := 30.0
const TELEPORT_SPEED := 90.0
## New bodies per peer: a token bucket, and at most one per physics frame.
const SPAWN_PER_SEC := 30.0
const SPAWN_BURST := 3.0
## Removals per peer (freeing a rig costs the client less than building one).
const DESPAWN_PER_SEC := 60.0
const DESPAWN_BURST := 6.0
const DESPAWN_PER_FRAME := 2
## A body no client holds, far from all of them, skips looks: one per this
## many metres past its way-in distance (a car covers ~20 m a look), at most
## SKIP_MAX looks (2 s). A client that jumps (taxi, respawn) clears every skip.
const SKIP_METRES := 25.0
const SKIP_MAX := 8
const JUMP_METRES := 40.0
const META := &"net_interest"
## Clients: on a parked placed body, the process mode to restore.
const PARKED := &"net_parked"

static var current: NetInterest
## Debug A/B: --no-net-interest turns the system off for this process.
static var _flag_off := false
static var _flag_read := false
## Debug A/B: --no-placed-interest leaves the map-placed bodies public.
static var _placed_off := false
## Clients: placed messages applied here, the slowest one and the first
## (the join's park-everything pass), in microseconds. The perf bench reads it.
static var apply_count := 0
static var apply_worst_usec := 0
static var apply_reset_usec := 0

## One managed body.
class Entry:
	var node: Node3D
	var npc: Npc
	var car: Vehicle
	var syncs: Array[MultiplayerSynchronizer] = []
	var public := false
	var gone := false
	## Looks left to skip (see SKIP_METRES).
	var skip := 0
	## peer -> true while that peer holds the body.
	var seen: Dictionary = {}
	## peer -> 1 queued to come in, -1 queued to go out (cancelled by erasing).
	var queued: Dictionary = {}
	## Map-placed: in the world scene on every peer (see [method adopt_placed]).
	var placed := false
	## Placed only: peer -> what that peer was last told (true: holds it,
	## false: parked).
	var told: Dictionary = {}


## Per-peer state: where it looks from and its spawn / despawn budget.
class PeerState:
	var points := PackedVector3Array()
	## The client's view distance scale: its NPCs and cars hide at cull range
	## x this.
	var scale := 1.0
	var last_pos := Vector3.INF
	var last_usec := 0
	var tokens_in := SPAWN_BURST
	var tokens_out := DESPAWN_BURST
	## [Entry, distance] rows, nearest first / farthest first.
	var queue_in: Array = []
	var queue_out: Array = []
	## Placed bodies: the first full pass went out ([method _placed_reset]).
	var placed_ready := false
	## Placed bodies to park (world-relative paths) and to hand back (Entries)
	## on this peer, sent once a physics frame ([method _flush_placed]).
	var park_out: Array = []
	var unpark_out: Array[Entry] = []


var _entries: Dictionary = {}  # Node -> Entry
## Round-robin order of the evaluation slices.
var _order: Array[Entry] = []
## Gone entries [member _order] may hold with no client connected before
## [method _physics_process] sweeps them.
const ORDER_SLACK := 64
var _cursor := 0
## Bodies spawned since the last frame, looked at once straight away.
var _fresh: Array[Entry] = []
var _peers: Dictionary = {}  # peer id -> PeerState
var _views_left := 0.0
## Totals since the session started (the perf bench, probe and smoke read these).
var spawns := 0
var despawns := 0
## Placed bodies handed back to / parked on a peer (after its first pass).
var placed_in := 0
var placed_out := 0
var filtered_broadcasts := 0
## Main-thread cost: microseconds per physics frame, averaged over the last
## second, and the worst single frame in it.
var cost_usec := 0.0
var cost_worst_usec := 0
## The part of [member cost_usec] spent handing bodies to Godot (spawn and
## despawn packets are built inside set_visibility_for).
var cost_send_usec := 0.0
var _cost_acc := 0
var _cost_send_acc := 0
var _cost_frames := 0
var _cost_peak := 0
var _cost_left := 1.0


## True when this process runs interest management at all.
static func enabled() -> bool:
	if not ENABLED:
		return false
	if not _flag_read:
		_flag_read = true
		var args := OS.get_cmdline_user_args()
		_flag_off = OS.is_debug_build() and args.has("--no-net-interest")
		_placed_off = OS.is_debug_build() and args.has("--no-placed-interest")
	return not _flag_off


## True when this process manages the map-placed bodies too.
static func placed_enabled() -> bool:
	return enabled() and PLACED and not _placed_off


## Server: the manager for this session, made on first use.
static func ensure(world: Node) -> NetInterest:
	if not enabled() or world == null:
		return null
	if current != null and is_instance_valid(current) and current.is_inside_tree():
		return current
	var made := NetInterest.new()
	made.name = "NetInterest"
	world.add_child(made)
	return made


## Server, from the spawn functions: [param node] was just instanced and is
## not in the tree yet. NPCs always, traffic only while ambient.
static func adopt(node: Node) -> void:
	if node == null or not enabled() or not Net.is_server():
		return
	var world := WorldRuntime.current
	if world == null or not world.is_inside_tree():
		return
	var mgr := ensure(world)
	if mgr != null:
		mgr._adopt(node)


## Server, when the session starts: every map-placed NPC and car under
## [param world] is managed from here on. They stay public until a client
## connects, then each client holds the ones near it.
static func adopt_placed(world: Node) -> void:
	if world == null or not placed_enabled() or not Net.is_server() or not world.is_inside_tree():
		return
	var mgr := ensure(world)
	if mgr == null:
		return
	for group: StringName in [Npc.GROUP, Vehicle.GROUP]:
		for node: Node in world.get_tree().get_nodes_in_group(group):
			if is_placed(node, world) and not node.has_meta(META):
				mgr._adopt(node, true)


## A body saved in a scene under [param world] (it has an owner), not one a
## spawner or a script made at runtime. Same answer on every peer.
static func is_placed(node: Node, world: Node) -> bool:
	return node != null and node.owner != null and (node is Npc or node is Vehicle) \
		and world != null and world.is_ancestor_of(node)


## Server: [param node] goes to every peer now, not at the next look. A
## traffic car a player takes calls this before its driver changes: a car
## first spawned on a peer while a client already drives it would arrive
## without its pose synchronizer's id (the server no longer owns that one).
## It stays public (the `net_public` meta).
static func release(node: Node) -> void:
	if current == null or node == null or not Net.is_server():
		return
	node.set_meta(&"net_public", true)
	var e: Entry = current._entries.get(node)
	if e != null and not e.public:
		current._set_public(e, true, current.multiplayer.get_peers())
		current._flush_placed()


## Server: [param node] goes to every peer now, before an RPC every peer must
## get (a player getting into a placed car: the mount call). Unlike
## [method release] it is not for good: the next look keeps it public only
## while the usual rules say so (occupied, props aboard).
static func publish(node: Node) -> void:
	if current == null or node == null or not Net.is_server():
		return
	var e: Entry = current._entries.get(node)
	if e != null and not e.public:
		current._set_public(e, true, current.multiplayer.get_peers())
		current._flush_placed()


## False when [param peer] does not hold [param node] (or the body it is part
## of) right now. Always true off the server, for unmanaged nodes, and with
## the system off.
static func can_see(node: Node, peer: int) -> bool:
	if current == null or node == null or peer <= 0 or not Net.is_server():
		return true
	var root := managed_root(node)
	if root == null:
		return true
	return current.sees(root, peer)


## The managed body [param node] belongs to (itself or an ancestor a few
## levels up), or null.
static func managed_root(node: Node) -> Node:
	var at := node
	for i in 5:
		if at == null:
			return null
		if at.has_meta(META):
			return at
		at = at.get_parent()
	return null


## The distance rule: a peer [param dist] metres from a body with this cull
## [param reach] should hold it ([param held]: it does now).
static func wants(dist: float, reach: float, held: bool) -> bool:
	return dist <= reach + (OUT_MARGIN if held else IN_MARGIN)


func _enter_tree() -> void:
	current = self


func _exit_tree() -> void:
	if current == self:
		current = null


func _ready() -> void:
	process_physics_priority = 100
	if not Net.peer_left.is_connected(_on_peer_left):
		Net.peer_left.connect(_on_peer_left)
	if not Net.peer_ready.is_connected(_on_peer_ready):
		Net.peer_ready.connect(_on_peer_ready)


## True while [param peer] holds the managed body [param root].
func sees(root: Node, peer: int) -> bool:
	var e: Entry = _entries.get(root)
	if e == null or e.public:
		return true
	return bool(e.seen.get(peer, false))


func is_public(root: Node) -> bool:
	var e: Entry = _entries.get(root)
	return e == null or e.public


## Managed bodies, public ones, how many each peer holds, and the totals.
## "placed" / "placed_public" count the map-placed ones among them.
func stats() -> Dictionary:
	var managed := 0
	var public := 0
	var placed := 0
	var placed_public := 0
	var held: Dictionary = {}
	for e: Entry in _entries.values():
		if e.gone or not is_instance_valid(e.node):
			continue
		managed += 1
		if e.placed:
			placed += 1
		if e.public:
			public += 1
			if e.placed:
				placed_public += 1
			continue
		for peer: int in e.seen:
			if e.seen[peer]:
				held[peer] = int(held.get(peer, 0)) + 1
	return {"managed": managed, "public": public, "placed": placed, "placed_public": placed_public,
		"held": held, "spawns": spawns, "despawns": despawns,
		"placed_in": placed_in, "placed_out": placed_out, "filtered_broadcasts": filtered_broadcasts,
		"cost_us_per_frame": snappedf(cost_usec, 0.1), "send_us_per_frame": snappedf(cost_send_usec, 0.1),
		"cost_worst_us": cost_worst_usec}


func _adopt(node: Node, placed: bool = false) -> void:
	var body := node as Node3D
	if body == null or _entries.has(body):
		return
	var e := Entry.new()
	e.node = body
	e.npc = body as Npc
	e.car = body as Vehicle
	if e.npc == null and e.car == null:
		return
	for sync_name: StringName in [&"Sync", &"ServerSync"]:
		var sync := body.get_node_or_null(NodePath(sync_name)) as MultiplayerSynchronizer
		if sync != null:
			e.syncs.append(sync)
	if e.syncs.is_empty():
		return
	if placed:
		# Already in the tree and public: the first look with a client
		# connected takes it private (_set_public).
		e.placed = true
		e.public = true
	else:
		# Spawn visibility is decided when the body is ready (after this):
		# private from the start, so no peer gets it until it is looked at.
		for sync: MultiplayerSynchronizer in e.syncs:
			sync.public_visibility = false
	body.set_meta(META, true)
	_entries[body] = e
	_order.append(e)
	_fresh.append(e)
	body.tree_exiting.connect(_forget.bind(body), CONNECT_ONE_SHOT)


func _forget(body: Node) -> void:
	var e: Entry = _entries.get(body)
	if e != null:
		e.gone = true
		# A placed body the host frees (a corpse past its time): Godot frees
		# nothing on the clients, so every copy that shows it is parked.
		if e.placed and body.is_queued_for_deletion() and is_inside_tree():
			var path := _rel_path(body)
			for peer: int in e.told:
				var st: PeerState = _peers.get(peer)
				if e.told[peer] and st != null and st.placed_ready:
					st.park_out.append(path)
	_entries.erase(body)


func _on_peer_ready(_peer: int) -> void:
	# The joiner's player is spawned right after this; look again soon.
	_views_left = minf(_views_left, 0.05)


func _on_peer_left(peer: int) -> void:
	_peers.erase(peer)
	# Never call set_visibility_for on a peer that is gone (Godot would re-add
	# its replication state). The flag is dropped from our table only.
	for e: Entry in _entries.values():
		e.seen.erase(peer)
		e.queued.erase(peer)
		e.told.erase(peer)


func _physics_process(delta: float) -> void:
	if not Net.is_server():
		return
	var t0 := Time.get_ticks_usec()
	var remote := multiplayer.get_peers()
	_views_left -= delta
	if _views_left <= 0.0:
		_views_left = TICK
		_refresh_views(remote)
		if placed_enabled():
			for peer: int in remote:
				var st: PeerState = _peers.get(peer)
				if st != null and not st.placed_ready and not st.points.is_empty():
					_placed_reset(peer, st)
	if not remote.is_empty():
		var states: Array[PeerState] = []
		for peer: int in remote:
			states.append(_peers.get(peer))
		for e: Entry in _fresh:
			if not e.gone and is_instance_valid(e.node) and e.node.is_inside_tree():
				_evaluate(e, remote, states)
		_slice(remote, states, delta)
		var t1 := Time.get_ticks_usec()
		_drain(remote, delta)
		_flush_placed()
		_cost_send_acc += Time.get_ticks_usec() - t1
	elif _order.size() > _entries.size() + ORDER_SLACK:
		# Only _slice drops gone bodies, and it runs only with a client
		# connected: a solo or empty host listed every NPC and car it ever
		# spawned (~300 a minute while moving).
		for i in range(_order.size() - 1, -1, -1):
			if _order[i].gone or not is_instance_valid(_order[i].node):
				_order.remove_at(i)
		_cursor = 0
	_fresh.clear()
	_note_cost(Time.get_ticks_usec() - t0, delta)


## Looks at the next share of bodies, so each comes round once per TICK.
func _slice(remote: PackedInt32Array, states: Array[PeerState], delta: float) -> void:
	var n := _order.size()
	if n == 0:
		return
	var count := mini(ceili(float(n) * delta / TICK), n)
	while count > 0 and not _order.is_empty():
		if _cursor >= _order.size():
			_cursor = 0
		var e := _order[_cursor]
		if e.gone or not is_instance_valid(e.node):
			_order.remove_at(_cursor)
			continue
		_cursor += 1
		count -= 1
		if e.skip > 0:
			e.skip -= 1
		elif e.node.is_inside_tree():
			_evaluate(e, remote, states)


## One body for every peer: public, or queued in / out per peer.
## [param states] lines up with [param remote] (null: no view yet).
func _evaluate(e: Entry, remote: PackedInt32Array, states: Array[PeerState]) -> void:
	var pub := _wants_public(e)
	if pub != e.public:
		_set_public(e, pub, remote)
	if pub:
		return
	var at := e.node.global_position
	var reach := _range_of(e)
	var forced := PackedInt32Array()
	var forced_read := false
	var gap := INF
	var kept := false
	for i in remote.size():
		var st := states[i]
		if st == null or (e.placed and not st.placed_ready):
			continue
		var peer := remote[i]
		var held := bool(e.seen.get(peer, false))
		var d := INF
		for p: Vector3 in st.points:
			d = minf(d, p.distance_to(at))
		# NPCs and cars hide at cull range x the client's view scale.
		var range_here := reach * st.scale
		gap = minf(gap, d - range_here - IN_MARGIN)
		var want := d <= range_here + (OUT_MARGIN if held else IN_MARGIN)
		if not want:
			if not forced_read:
				forced = _forced(e)
				forced_read = true
			if forced.has(peer):
				want = true
				d = -1.0
		kept = kept or want or held
		if want == held:
			if not e.queued.is_empty():
				e.queued.erase(peer)
			continue
		if e.placed:
			# Nothing to build on the client (the body is there, parked):
			# no budget, straight away.
			_set_seen(e, peer, want)
			continue
		var dir := 1 if want else -1
		if int(e.queued.get(peer, 0)) == dir:
			continue
		e.queued[peer] = dir
		if want:
			_insert(st.queue_in, e, d, true)
		else:
			_insert(st.queue_out, e, d, false)
	if not kept and gap < INF:
		e.skip = clampi(int(gap / SKIP_METRES), 0, SKIP_MAX)


## Keeps [param queue] sorted: nearest first when [param ascending].
static func _insert(queue: Array, e: Entry, d: float, ascending: bool) -> void:
	var at := queue.bsearch_custom(d, func(row: Array, key: float) -> bool:
		return float(row[1]) < key if ascending else float(row[1]) > key)
	queue.insert(at, [e, d])


## Spends each peer's budget: nearest new bodies first, farthest leavers first.
func _drain(remote: PackedInt32Array, delta: float) -> void:
	for peer: int in remote:
		var st: PeerState = _peers.get(peer)
		if st == null:
			continue
		st.tokens_in = minf(st.tokens_in + SPAWN_PER_SEC * delta, SPAWN_BURST)
		st.tokens_out = minf(st.tokens_out + DESPAWN_PER_SEC * delta, DESPAWN_BURST)
		# A body kept for this peer (distance -1, sorted first) does not wait
		# for the budget: a cop just sent after them, the NPC they talk to.
		while not st.queue_in.is_empty() \
				and (st.tokens_in >= 1.0 or float((st.queue_in[0] as Array)[1]) < 0.0):
			var e: Entry = (st.queue_in.pop_front() as Array)[0]
			if e.gone or int(e.queued.get(peer, 0)) != 1:
				continue
			e.queued.erase(peer)
			if e.public or bool(e.seen.get(peer, false)) or not is_instance_valid(e.node):
				continue
			_set_seen(e, peer, true)
			st.tokens_in -= 1.0
			spawns += 1
			break
		var out := 0
		while out < DESPAWN_PER_FRAME and st.tokens_out >= 1.0 and not st.queue_out.is_empty():
			var e: Entry = (st.queue_out.pop_front() as Array)[0]
			if e.gone or int(e.queued.get(peer, 0)) != -1:
				continue
			e.queued.erase(peer)
			if e.public or not bool(e.seen.get(peer, false)) or not is_instance_valid(e.node):
				continue
			# Something may have tied it to this peer since it was queued.
			if _forced(e).has(peer):
				continue
			_set_seen(e, peer, false)
			st.tokens_out -= 1.0
			despawns += 1
			out += 1


func _set_seen(e: Entry, peer: int, on: bool) -> void:
	e.seen[peer] = on
	for sync: MultiplayerSynchronizer in e.syncs:
		if is_instance_valid(sync) and sync.is_multiplayer_authority():
			sync.set_visibility_for(peer, on)
	if e.placed:
		_note_placed(e, peer, on or e.public)


func _set_public(e: Entry, on: bool, remote: PackedInt32Array) -> void:
	e.public = on
	e.queued.clear()
	if not on:
		# Back to per-peer: keep it on the peers that are near; the rest drop
		# when public goes off below.
		var at := e.node.global_position
		var forced := _forced(e)
		for peer: int in remote:
			var st: PeerState = _peers.get(peer)
			var keep := forced.has(peer) \
				or (st != null and _distance(st.points, at) <= _range_of(e) * st.scale + IN_MARGIN)
			_set_seen(e, peer, keep)
	for sync: MultiplayerSynchronizer in e.syncs:
		if is_instance_valid(sync) and sync.is_multiplayer_authority():
			sync.public_visibility = on
	if on:
		for peer: int in remote:
			e.seen[peer] = true
			if e.placed:
				_note_placed(e, peer, true)


func _wants_public(e: Entry) -> bool:
	if e.node.has_meta(&"net_public"):
		return true
	if e.npc != null:
		return e.npc.has_meta(&"job_key")
	var car := e.car
	if car.is_occupied() or (not e.placed and not car.is_ambient_traffic()):
		return true
	# A car with props riding in it: every peer pins those props to it.
	for volume: StorageVolume in car._stow_volumes:
		if is_instance_valid(volume) and not volume._held.is_empty():
			return true
	return false


## Peers that keep this body whatever the distance.
func _forced(e: Entry) -> PackedInt32Array:
	var out := PackedInt32Array()
	var npc := e.npc
	if npc != null:
		_add_peer(out, npc._talking_to)
		_add_peer(out, npc._looting_peer)
		_add_peer(out, npc.net_carried_by)
		_add_peer(out, npc._suspect_peer)
		_add_peer(out, npc._calling_peer)
		_add_peer(out, npc._brawl_peer)
		var cop := npc as PoliceNpc
		if cop != null:
			_add_peer(out, cop.net_target_peer)
		else:
			var hostile := npc as HostileNpc
			if hostile != null:
				_add_peer(out, hostile.net_target_peer)
		return out
	var car := e.car
	_add_peer(out, car._lockpick_peer)
	if is_instance_valid(car._wanted_target):
		_add_peer(out, car._wanted_target.peer_id)
	return out


static func _add_peer(out: PackedInt32Array, peer: int) -> void:
	if peer > 0:
		out.append(peer)


func _range_of(e: Entry) -> float:
	if e.car != null:
		return maxf(e.car._cull_range, e.car.mesh_cull_range)
	return e.npc._view_range()


static func _distance(points: PackedVector3Array, at: Vector3) -> float:
	var best := INF
	for p: Vector3 in points:
		best = minf(best, p.distance_to(at))
	return best


## Where each peer looks from: its body or car, a point ahead along its
## motion, and for a dead or downed peer (who may be spectating) every living
## player too.
func _refresh_views(remote: PackedInt32Array) -> void:
	var players: Dictionary = {}
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var p := node as Player
		if p != null and p.is_inside_tree():
			players[p.peer_id] = p
	var now := Time.get_ticks_usec()
	var jumped := false
	for peer: int in remote:
		var st: PeerState = _peers.get(peer)
		if st == null:
			st = PeerState.new()
			_peers[peer] = st
		var pts := PackedVector3Array()
		if WorldRuntime.current != null:
			st.scale = WorldRuntime.current.view_scale_of(peer)
		var me := players.get(peer) as Player
		if me != null:
			var at := me.view_position()
			pts.append(at)
			if st.last_pos == Vector3.INF or st.last_pos.distance_to(at) > JUMP_METRES:
				jumped = true
			if st.last_pos != Vector3.INF and st.last_usec > 0:
				var dt := float(now - st.last_usec) / 1000000.0
				if dt > 0.02:
					var vel := (at - st.last_pos) / dt
					var speed := vel.length()
					if speed > 1.0 and speed < TELEPORT_SPEED:
						pts.append(at + vel.limit_length(LOOKAHEAD_MAX / LOOKAHEAD) * LOOKAHEAD)
			st.last_pos = at
			st.last_usec = now
			# Only a heist or raid death spectates (Player._begin_heist_spectate);
			# any other death watches its own body.
			if me.is_dead() and (Heists.is_running() or HqRaid.is_running()):
				for other: int in players:
					var mate := players[other] as Player
					if other != peer and not mate.is_dead():
						pts.append(mate.view_position())
		st.points = pts
	for peer: int in _peers.keys():
		if not remote.has(peer):
			_peers.erase(peer)
	if jumped:
		# A new client, a teleport or a taxi ride: look at everything again.
		for e: Entry in _order:
			e.skip = 0


func _note_cost(usec: int, delta: float) -> void:
	_cost_acc += usec
	_cost_frames += 1
	_cost_peak = maxi(_cost_peak, usec)
	_cost_left -= delta
	if _cost_left > 0.0:
		return
	_cost_left = 1.0
	cost_usec = float(_cost_acc) / maxf(float(_cost_frames), 1.0)
	cost_send_usec = float(_cost_send_acc) / maxf(float(_cost_frames), 1.0)
	cost_worst_usec = _cost_peak
	_cost_acc = 0
	_cost_send_acc = 0
	_cost_frames = 0
	_cost_peak = 0


# --------------------------------------------------------------------------
# Map-placed bodies
# --------------------------------------------------------------------------

## Server: [param peer] now holds placed [param e] or not ([param held]).
## Sent with the frame's others ([method _flush_placed]); a peer that has not
## had its first pass yet gets it there ([method _placed_reset]).
func _note_placed(e: Entry, peer: int, held: bool) -> void:
	var st: PeerState = _peers.get(peer)
	if st == null or not st.placed_ready or bool(e.told.get(peer, false)) == held:
		return
	e.told[peer] = held
	if held:
		placed_in += 1
		st.unpark_out.append(e)
	else:
		placed_out += 1
		# Parks go first on the client, so a hand-back later in the same
		# message (or this frame) still wins.
		st.unpark_out.erase(e)
		st.park_out.append(_rel_path(e.node))


## Server: each peer's parks and hand-backs for this frame, one RPC each. A
## handed-back body's state is read here, after this frame's changes.
func _flush_placed() -> void:
	for peer: int in _peers:
		var st: PeerState = _peers[peer]
		if st.park_out.is_empty() and st.unpark_out.is_empty():
			continue
		var unparks: Array = []
		for e: Entry in st.unpark_out:
			if not e.gone and is_instance_valid(e.node) and e.node.is_inside_tree() \
					and bool(e.told.get(peer, false)):
				unparks.append(_placed_state(e))
		_send_placed(peer, false, st.park_out, unparks)
		st.park_out = []
		st.unpark_out.clear()


## Server: [param peer]'s first look with a view. Its copies of the placed
## bodies are all parked but the ones it holds, which come with their state.
func _placed_reset(peer: int, st: PeerState) -> void:
	var remote := multiplayer.get_peers()
	var unparks: Array = []
	for e: Entry in _order:
		if not e.placed or e.gone or not is_instance_valid(e.node) or not e.node.is_inside_tree():
			continue
		# Bodies adopted before any client came are still public.
		var pub := _wants_public(e)
		if pub != e.public:
			_set_public(e, pub, remote)
		var held := e.public
		if not held:
			held = _distance(st.points, e.node.global_position) <= _range_of(e) * st.scale + IN_MARGIN \
				or _forced(e).has(peer)
			if held != bool(e.seen.get(peer, false)):
				_set_seen(e, peer, held)
		e.told[peer] = held
		if held:
			unparks.append(_placed_state(e))
	st.placed_ready = true
	_send_placed(peer, true, [], unparks)


func _send_placed(peer: int, reset: bool, parks: Array, unparks: Array) -> void:
	var world := get_parent() as WorldRuntime
	if world == null or not multiplayer.get_peers().has(peer):
		return
	world._rpc_placed.rpc_id(peer, reset, parks, unparks)


func _rel_path(node: Node) -> NodePath:
	return get_parent().get_path_to(node)


## Server: what a peer needs to show placed [param e] as it is now after
## missing its syncs and RPCs: the pose, every property its synchronizers
## carry, and the state RPCs set (applied in [method _unpark]).
func _placed_state(e: Entry) -> Dictionary:
	var body := e.node
	var props: Dictionary = {}
	for sync: MultiplayerSynchronizer in e.syncs:
		if not is_instance_valid(sync) or sync.replication_config == null \
				or sync.get_node_or_null(sync.root_path) != body:
			continue
		for path: NodePath in sync.replication_config.get_properties():
			var target := _prop_node(body, path)
			if target != null:
				props[String(path)] = target.get_indexed(_prop_name(path))
	var row := {"p": _rel_path(body), "t": body.global_transform, "s": props}
	var npc := e.npc
	if npc != null:
		row["rag"] = npc._ragdolling
		row["vacant"] = npc._vacant
		row["hands"] = npc._hands_up
		row["guard"] = npc.guard_armed
		if npc.inventory != null:
			row["slots"] = npc.inventory.slots
		return row
	var car := e.car
	row["radio"] = car.net_radio
	row["song"] = car.song_state()
	var trunk: Array = []
	for volume: StorageVolume in car._stow_volumes:
		if is_instance_valid(volume):
			trunk.append([car.get_path_to(volume), volume._snapshot_rows()])
	row["trunk"] = trunk
	if car.inventory != null:
		row["slots"] = car.inventory.slots
	return row


static func _prop_node(root: Node, path: NodePath) -> Node:
	if path.get_name_count() == 0:
		return root
	return root.get_node_or_null(NodePath(path.get_concatenated_names()))


static func _prop_name(path: NodePath) -> NodePath:
	return NodePath(path.get_concatenated_subnames())


## Clients ([method WorldRuntime._rpc_placed]): parks the placed bodies at
## [param parks] (world-relative paths) and hands back the [param unparks]
## rows ([method _placed_state]). [param reset] is the session's first
## message: every other placed body is parked as well.
static func apply_placed(world: Node, reset: bool, parks: Array, unparks: Array) -> void:
	if world == null or not world.is_inside_tree():
		return
	var t0 := Time.get_ticks_usec()
	_apply_placed(world, reset, parks, unparks)
	var spent := Time.get_ticks_usec() - t0
	apply_count += 1
	apply_worst_usec = maxi(apply_worst_usec, spent)
	if reset:
		apply_reset_usec = spent


static func _apply_placed(world: Node, reset: bool, parks: Array, unparks: Array) -> void:
	if reset:
		var listed: Dictionary = {}
		for row: Variant in unparks:
			listed[String((row as Dictionary).get("p", NodePath()))] = true
		for group: StringName in [Npc.GROUP, Vehicle.GROUP]:
			for node: Node in world.get_tree().get_nodes_in_group(group):
				if is_placed(node, world) and not listed.has(String(world.get_path_to(node))):
					_park(node as Node3D)
	for path: Variant in parks:
		var node := world.get_node_or_null(path as NodePath)
		if is_placed(node, world):
			_park(node as Node3D)
	for row: Variant in unparks:
		var data := row as Dictionary
		var node := world.get_node_or_null(data.get("p", NodePath()) as NodePath)
		if is_placed(node, world):
			_unpark(node as Node3D, data)


## True while this peer's copy of placed [param body] is parked.
static func is_parked(body: Node) -> bool:
	return body != null and body.has_meta(PARKED)


## Hidden, not processing, and out of the physics space (a disabled
## CollisionObject3D leaves it), its 911 / eye meters and seats cleared: a
## copy nobody streams to this peer any more.
static func _park(body: Node3D) -> void:
	if body == null or body.has_meta(PARKED):
		return
	body.set_meta(PARKED, body.process_mode)
	var npc := body as Npc
	if npc != null:
		# Out of the sleeper sweep (it would show the rig again).
		npc._wake()
		npc.net_call = 0.0
		npc.net_suspicion = 0.0
	var car := body as Vehicle
	if car != null:
		car._stop_snapshots()
		# A car with anyone in it is public, never parked.
		car.net_occupants = PackedInt32Array()
		car.net_driver = 0
	body.visible = false
	body.process_mode = Node.PROCESS_MODE_DISABLED


## Puts [param data] ([method _placed_state]) on [param body] and brings it
## back: synced properties, pose, then what the RPCs it missed would have set.
static func _unpark(body: Node3D, data: Dictionary) -> void:
	var props: Dictionary = data.get("s", {})
	for key: Variant in props:
		var path := NodePath(String(key))
		var target := _prop_node(body, path)
		if target != null:
			target.set_indexed(_prop_name(path), props[key])
	var xform: Variant = data.get("t")
	if xform is Transform3D:
		body.global_transform = xform
		# Shows where it is now, not sliding over from where it was parked.
		body.reset_physics_interpolation()
	if body.has_meta(PARKED):
		body.process_mode = int(body.get_meta(PARKED)) as Node.ProcessMode
		body.remove_meta(PARKED)
		body.visible = true
	var npc := body as Npc
	if npc != null:
		var rag := bool(data.get("rag", false))
		var dead := npc.health <= 0.0
		if rag and not npc._ragdolling:
			npc._rpc_ragdoll_begin(Vector3.ZERO, npc.global_position, dead)
		elif not rag and npc._ragdolling:
			npc._rpc_ragdoll_end(npc.net_position, npc.net_yaw)
		elif rag and dead:
			npc._set_search_prompt()
		# Its replicated limb_mask came with the row's sync values.
		if npc.character != null and npc.character.limb_mask() != (npc.limb_mask if dead else 0):
			npc.sync_limbs()
		# Shop staff the VendorGuard keeps: a cleared corpse stays hidden at
		# its post; one restored since this copy saw it die or fade stands up.
		if bool(data.get("vacant", false)):
			npc._rpc_vacate(true)
		elif not dead and (npc._vacant or npc._body_clearing):
			npc._rpc_post_restore(npc.net_position, npc.net_yaw)
		var hands := bool(data.get("hands", false))
		if hands != npc._hands_up:
			npc._rpc_hands_up(hands)
		var guard := bool(data.get("guard", false))
		if guard != npc.guard_armed:
			npc._rpc_guard_arm(guard)
		npc._wake()
		npc._apply_cull()
	var car := body as Vehicle
	if car != null:
		car.net_radio = bool(data.get("radio", car.net_radio))
		car.apply_song_state(data.get("song", []) as Array)
		for pair: Variant in data.get("trunk", []):
			var volume := car.get_node_or_null((pair as Array)[0] as NodePath) as StorageVolume
			if volume != null:
				volume._apply_snapshot((pair as Array)[1] as Array, true)
		# Doors and trunks as they are now, not swinging over from before.
		car.snap_panels()
		car._wake()
		car._apply_cull()
		car._tick_radio()
	var slots: Variant = data.get("slots")
	var inventory := body.get(&"inventory") as Inventory
	if slots is Array and inventory != null:
		inventory._apply_slots(slots)
