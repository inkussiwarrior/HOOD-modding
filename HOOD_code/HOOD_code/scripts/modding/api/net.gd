extends RefCounted

## `hood.net`: messages between the players' copies of a mod, and values the
## host shares with every player (players joining later get them too). Works
## the same solo (you are the host) and in co-op. Carried by [Net]
## ([method Net.send_mod_message], signal [signal Net.mod_message]).
##
##   hood.net.is_online() / is_host() / my_id() / peers()
##   hood.net.on(mod.id, "channel", func(from_id, data): ...)
##   hood.net.send_to_host(mod.id, "channel", data)   # client -> host (to yourself when hosting)
##   hood.net.broadcast(mod.id, "channel", data)      # host -> every other player
##   hood.net.send_to(peer_id, mod.id, "channel", data)
##   hood.net.share(mod.id, "key", value)             # host only
##   hood.net.shared(mod.id, "key", fallback)
##   hood.net.on_shared(mod.id, func(key, value): ...)
##   hood.net.host_has_mod("some_mod")
##
## Data must be plain values (numbers, text, vectors, arrays, dictionaries),
## at most 64 KB a message. The host checks who sent each message (the
## connection says, not the message) and drops a client's flood. Clients talk
## to the host only: a message for another client goes through the host's
## copy of the mod. A message for a mod that is not running here is dropped.

## Reserved mod id for the API's own host -> client messages.
const OWN := "_hood"

var hood
## "mod|channel" -> [Callable(from_id, data)]
var _handlers: Dictionary = {}
## mod id -> {key: value}; the host owns them.
var _shared: Dictionary = {}
## mod id -> [Callable(key, value)]
var _shared_handlers: Dictionary = {}
## What the host said when this client joined: {"mods": [ids]} (empty when hosting).
var host_info: Dictionary = {}
## Values came from a host (cleared when leaving it).
var _from_host := false
var _attached := false


func _init(api: Variant) -> void:
	hood = api


## Connects to [Net] (once; [HoodApi] does it when the autoloads are up).
func attach() -> void:
	if _attached:
		return
	_attached = true
	Net.mod_message.connect(_on_message)
	Net.peer_ready.connect(_on_peer_ready)
	Net.session_ended.connect(_on_session_ended)


func is_online() -> bool:
	return Net.is_online()


## True when hosting or playing solo.
func is_host() -> bool:
	return not Net.is_online() or Net.is_server()


func my_id() -> int:
	return Net.local_id() if Net.is_online() else NetUtil.SERVER_ID


## The other players in the session (peer ids).
func peers() -> PackedInt32Array:
	var out := PackedInt32Array()
	if not Net.is_online():
		return out
	var me := my_id()
	for id: Variant in Net.peers:
		if int(id) != me:
			out.append(int(id))
	return out


func on(mod_id: String, channel: String, callback: Callable) -> void:
	(_handlers.get_or_add(mod_id + "|" + channel, []) as Array).append(callback)


func send_to_host(mod_id: String, channel: String, data: Variant = null) -> bool:
	if is_host():
		if not Net.mod_data_ok(data):
			return false
		_deliver(my_id(), mod_id, channel, data)
		return true
	return Net.send_mod_message(NetUtil.SERVER_ID, mod_id, channel, data)


## Host only: to every other player. How many it went to.
func broadcast(mod_id: String, channel: String, data: Variant = null) -> int:
	if not Net.is_online() or not Net.is_server() or not _mod_ok(mod_id):
		return 0
	var sent := 0
	for id: int in peers():
		if Net.send_mod_message(id, mod_id, channel, data):
			sent += 1
	return sent


## To one player. A client can only reach the host; to yourself it is
## delivered here.
func send_to(peer_id: int, mod_id: String, channel: String, data: Variant = null) -> bool:
	if peer_id == my_id():
		return send_to_host(mod_id, channel, data) if is_host() else _local(mod_id, channel, data)
	if not Net.is_online() or not _mod_ok(mod_id):
		return false
	return Net.send_mod_message(peer_id, mod_id, channel, data)


## Host only: sets a value every player has ([method shared]), now and when
## they join later. [method on_shared] callbacks run on every player.
func share(mod_id: String, key: String, value: Variant) -> bool:
	if not is_host() or not _mod_ok(mod_id) or not Net.mod_data_ok(value):
		return false
	(_shared.get_or_add(mod_id, {}) as Dictionary)[key] = value
	_emit_shared(mod_id, key, value)
	if Net.is_online():
		Net.send_mod_message(0, OWN, "shared", {"mod": mod_id, "key": key, "value": value})
	return true


func shared(mod_id: String, key: String, fallback: Variant = null) -> Variant:
	return (_shared.get(mod_id, {}) as Dictionary).get(key, fallback)


func on_shared(mod_id: String, callback: Callable) -> void:
	(_shared_handlers.get_or_add(mod_id, []) as Array).append(callback)


## Does the host run [param mod_id]? (Asked on the host: is it running here.)
func host_has_mod(mod_id: String) -> bool:
	if is_host():
		return hood.is_mod_loaded(mod_id)
	return (host_info.get("mods", []) as Array).has(mod_id)


## Drops [param mod_id]'s handlers and shared values (tools and tests).
func forget_mod(mod_id: String) -> void:
	for key: String in _handlers.keys():
		if key.begins_with(mod_id + "|"):
			_handlers.erase(key)
	_shared_handlers.erase(mod_id)
	_shared.erase(mod_id)


# --------------------------------------------------------------------------
# Internals
# --------------------------------------------------------------------------

func _mod_ok(mod_id: String) -> bool:
	return mod_id != "" and not mod_id.begins_with("_")


func _local(mod_id: String, channel: String, data: Variant) -> bool:
	if not Net.mod_data_ok(data):
		return false
	_deliver(my_id(), mod_id, channel, data)
	return true


func _on_message(from_id: int, mod_id: String, channel: String, data: Variant) -> void:
	if mod_id == OWN:
		# Net only lets the host send these.
		if from_id == NetUtil.SERVER_ID and not Net.is_server():
			_on_own(channel, data)
		return
	_deliver(from_id, mod_id, channel, data)


func _deliver(from_id: int, mod_id: String, channel: String, data: Variant) -> void:
	if not hood.is_mod_loaded(mod_id):
		return
	for cb: Callable in _handlers.get(mod_id + "|" + channel, []):
		if cb.is_valid():
			cb.call(from_id, data)


func _emit_shared(mod_id: String, key: String, value: Variant) -> void:
	for cb: Callable in _shared_handlers.get(mod_id, []):
		if cb.is_valid():
			cb.call(key, value)


## Host: a player's world is loaded; tell them the host's mods and the
## shared values so far.
func _on_peer_ready(peer_id: int) -> void:
	if not Net.is_server() or peer_id == NetUtil.SERVER_ID:
		return
	Net.send_mod_message(peer_id, OWN, "hello", {"mods": hood.loaded_mod_ids(), "shared": _shared})


func _on_own(channel: String, data: Variant) -> void:
	if not data is Dictionary:
		return
	var d: Dictionary = data
	_from_host = true
	match channel:
		"hello":
			var mods: Array = []
			for id: Variant in d.get("mods", []) if d.get("mods") is Array else []:
				if id is String:
					mods.append(id)
			host_info = {"mods": mods}
			var all: Dictionary = d.get("shared", {}) if d.get("shared") is Dictionary else {}
			for mod_id: Variant in all:
				if not mod_id is String or not all[mod_id] is Dictionary:
					continue
				var values: Dictionary = all[mod_id]
				for key: Variant in values:
					if key is String:
						(_shared.get_or_add(mod_id, {}) as Dictionary)[key] = values[key]
						_emit_shared(mod_id, key, values[key])
			hood.log_info("multiplayer: the host runs %d mod(s)" % mods.size())
		"shared":
			if d.get("mod") is String and d.get("key") is String:
				(_shared.get_or_add(d["mod"], {}) as Dictionary)[d["key"]] = d.get("value")
				_emit_shared(d["mod"], d["key"], d.get("value"))


## Leaving a host: its values go with it.
func _on_session_ended(_reason: String) -> void:
	if _from_host:
		_shared.clear()
	_from_host = false
	host_info = {}
