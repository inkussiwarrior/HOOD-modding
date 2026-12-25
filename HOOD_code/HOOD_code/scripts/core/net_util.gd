class_name NetUtil
extends Object

## Network authority questions and player lookups, in one place.
##
## [b]Which "am I the server" to ask[/b] (they differ on purpose):
## - [method is_server] ([param node]): this peer runs the game logic for
##   [param node]. True on the listen-server, in a SOLO game, on the offline
##   title-screen world (its [OfflineMultiplayerPeer] is a server) and under a
##   NetLocal preview branch (its own offline API). False only on a connected
##   client. The default for "simulate here / skip on clients". Never decide it
##   in [code]_ready[/code]: the world loads under the title screen's offline
##   peer.
## - [method is_host]: a session is running and this peer hosts it ([Net] mode
##   HOST, SOLO included). False on the title screen and on clients. For saves
##   and for things that must not exist on the title-screen world.
## - [method in_session]: a session is running at all (host, SOLO or client).
## - [method from_server] ([param node]): inside an RPC, the call came from the
##   server (or was a local call). The gate for server -> client "any_peer"
##   RPCs on player-owned nodes.
##
## The player subtree sets its multiplayer authority to the owning peer so that
## movement can be client-driven. That means Godot's built-in "authority" RPC
## mode points at the *client*, and any server -> client call on those nodes is
## rejected. Those RPCs are declared "any_peer" instead and gated on
## [method from_server].

const SERVER_ID := 1

## "<script path>:<method>" -> the method's RPC is call_local.
static var _calls_local: Dictionary = {}
## peer id -> NodePath of its body under the world's Players node (built once;
## [method player_for_peer] runs per NPC per tick).
static var _peer_paths: Dictionary = {}


## This peer runs the game logic for [param node] (see the class notes): its
## multiplayer API has no peer, or is the server. Out of the tree there is no
## API to ask; [param out_of_tree] is the answer then (most callers: false).
static func is_server(node: Node, out_of_tree: bool = false) -> bool:
	if node == null or not node.is_inside_tree():
		return out_of_tree
	var api := node.multiplayer
	return api.multiplayer_peer == null or api.is_server()


## A session is running and this peer hosts it (SOLO included). False on the
## offline title-screen world and on clients. Same as [method NetManager.is_server].
static func is_host() -> bool:
	return Net != null and Net.is_server()


## A session is running (host, SOLO or client); false on the title screen.
static func in_session() -> bool:
	return Net != null and Net.is_online()


## The [Player] body of [param peer], or null (unknown peer, not spawned yet,
## left, or [param peer] <= 0). Never another peer's body: callers that want the
## host's own body for a local call ask for [constant SERVER_ID] or use
## [member UIManager.local_player] themselves. O(1) through the world's
## Players node (bodies are named by peer id), falling back to the [code]player[/code]
## group for bodies spawned elsewhere (tools).
static func player_for_peer(peer: int) -> Player:
	if peer <= 0:
		return null
	var world := WorldRuntime.current
	if world != null and is_instance_valid(world) and world.players_root != null:
		var path: Variant = _peer_paths.get(peer)
		if path == null:
			path = NodePath(str(peer))
			_peer_paths[peer] = path
		var named := world.players_root.get_node_or_null(path) as Player
		if named != null and named.peer_id == peer and named.is_inside_tree():
			return named
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	for node: Node in tree.get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and player.peer_id == peer:
			return player
	return null


## The body of whoever sent the RPC [param node] is handling, or null. A local
## call (sender 0) is null too: wrap it when the host's own body is meant.
static func sender_player(node: Node) -> Player:
	if node == null or not node.is_inside_tree():
		return null
	return player_for_peer(node.multiplayer.get_remote_sender_id())


## True when the current RPC came from the listen-server, or when the function
## was invoked locally (call_local, or single player with no peer at all).
static func from_server(node: Node) -> bool:
	var sender := node.multiplayer.get_remote_sender_id()
	return sender == 0 or sender == SERVER_ID


## Server, before an rpc_id(): [param peer] is connected and holds
## [param node]. A client far from a spawned NPC or traffic car does not have
## it ([NetInterest]); an rpc_id() to it would raise an engine error on the
## server. Broadcasts on the body itself are filtered by Godot.
static func can_see(node: Node, peer: int) -> bool:
	if node == null or peer <= 0 or not node.is_inside_tree():
		return false
	var api := node.multiplayer
	if not api.has_multiplayer_peer() or peer == api.get_unique_id():
		return true
	if not api.get_peers().has(peer):
		return false
	return NetInterest.can_see(node, peer)


## rpc() for a node that may sit under a spawned NPC or traffic car (its
## pockets, prompt, trunk). Godot only filters a broadcast on the body itself;
## one on a node under it went to every peer, and a peer that does not hold
## the body printed "node not found". Here only peers that hold it get it.
## Everything else (and the whole game with NetInterest off) is a plain rpc().
static func rpc_held(node: Node, method: StringName, args: Array = []) -> void:
	var mgr := NetInterest.current
	var root: Node = null
	if mgr != null and node.multiplayer.has_multiplayer_peer() and node.multiplayer.is_server():
		root = NetInterest.managed_root(node)
	if root == null or mgr.is_public(root):
		node.callv(&"rpc", [method] + args)
		return
	var api := node.multiplayer
	if _is_call_local(node, method):
		node.callv(&"rpc_id", [api.get_unique_id(), method] + args)
	for peer: int in api.get_peers():
		if mgr.sees(root, peer):
			node.callv(&"rpc_id", [peer, method] + args)
		else:
			mgr.filtered_broadcasts += 1


static func _is_call_local(node: Node, method: StringName) -> bool:
	var script := node.get_script() as Script
	if script == null:
		return false
	var key := "%s:%s" % [script.resource_path, method]
	if _calls_local.has(key):
		return _calls_local[key]
	var local := false
	var at := script
	while at != null:
		var config: Variant = at.get_rpc_config()
		if config is Dictionary and (config as Dictionary).has(method):
			local = bool(((config as Dictionary)[method] as Dictionary).get("call_local", false))
			break
		at = at.get_base_script()
	_calls_local[key] = local
	return local
