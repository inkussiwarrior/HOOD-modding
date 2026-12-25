class_name Dumpster
extends StorageContainer

## Map dumpster. Static, not a physics prop. Shared junk inventory that
## restocks on a new day when every slot is empty, or when it holds anything a
## player put in: that day's roll replaces it all, so a bin is never storage.
## The host keeps the bin's own share of each item ([member _own], the last
## roll, lowered as players take it); anything over it is a player's. Saved
## as `own` beside the slots; a save without it counts only junk-pool items
## as the bin's.
##
## The lid (`Dumpster_Head` in the model, pivot on its hinge) lifts while
## anyone has the dumpster window up and drops when the last one closes it
## or walks off. The server tracks who is looking; every peer animates.

const PhysicsUtil := preload("res://scripts/core/physics_util.gd")

const LOOT_IDS: Array[StringName] = [
	&"sheet_metal",
	&"screw_bag",
	&"long_wire_adaptor",
	&"electrical_component",
	&"metal_scrap",
]
## One weight per [constant LOOT_IDS] entry.
const LOOT_WEIGHTS: Array[int] = [5, 2, 2, 2, 3]
## One more pile than before metal scrap joined, so a bin still averages about
## four sheet metal (the printer quest's "a few bins") and the same parts.
const MIN_PILES := 4
const MAX_PILES := 7
## Pieces per pile; scrap is cheap, so it comes in bigger handfuls.
const LOOT_COUNT := Vector2i(1, 3)
const SCRAP_COUNT := Vector2i(2, 4)
const LID_NODE := "Dumpster_Head"
const LID_DEGREES := 35.0
const LID_SECONDS := 0.3
## Server: how often viewers who left or walked off are dropped.
const VIEWER_CHECK_SECONDS := 0.5
## One-time tip on the household's first dumpster search.
const TIP := &"first_dumpster"
## Sfx id every peer hears at the bin on each search (the Interactable's use
## sound, so it plays once per E on every peer).
const SEARCH_SOUND := &"dumpster_atm_interact"
## Its volume: 2.5x (+8 dB) the plain use sound's -8 dB, and the close-range
## cap ([method Sfx.play_at]) raised the same 8 dB over Godot's 3, so it is
## 2.5x louder at arm's length too, not held at the old cap.
const SEARCH_DB := 0.0
const SEARCH_MAX_DB := 11.0

var _last_stock_day: int = 0
var _lid: Node3D
var _lid_rest := Basis.IDENTITY
var _lid_amount := 0.0
var _lid_open := false
## Server: peers with the window up.
var _viewers: Dictionary = {}
var _viewer_check := 0.0
## Server: the bin's own units per item id (String -> int). More than this
## in the slots means a player put something in.
var _own: Dictionary = {}
## Server: true while the bin rolls or loads its own slots.
var _stocking := false


func _ready() -> void:
	refund_item_id = &""
	storage_label = "Dumpster"
	slot_count = 8
	super._ready()
	add_to_group(&"dumpster")
	if interactable != null:
		interactable.max_distance = 4.0
		interactable.sound_on_interact = SEARCH_SOUND
		interactable.sound_db = SEARCH_DB
		interactable.sound_max_db = SEARCH_MAX_DB
		interactable.refresh_visuals()
	_last_stock_day = GameState.day
	if inventory != null:
		if not has_meta(&"save_state"):
			_own = _tally()
		if not inventory.changed.is_connected(_on_bin_changed):
			inventory.changed.connect(_on_bin_changed)
	if not has_meta(&"build_ghost") and not GameState.day_changed.is_connected(_on_day_changed):
		GameState.day_changed.connect(_on_day_changed)
	_lid = find_child(LID_NODE, true, false) as Node3D
	if _lid != null:
		_lid_rest = _lid.basis
	# Ticks only while the lid moves or someone has the window up (placed
	# many times).
	set_process(false)
	if not NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		_ask_lid.call_deferred()


func _exit_tree() -> void:
	super._exit_tree()
	if GameState.day_changed.is_connected(_on_day_changed):
		GameState.day_changed.disconnect(_on_day_changed)


func _on_interacted(player: Node) -> void:
	super._on_interacted(player)
	var viewer := player as Player
	if NetUtil.is_server(self) and viewer != null:
		_viewers[viewer.peer_id] = true
		set_process(true)
		_set_lid(true)
		TipWindow.broadcast(TIP)
	if NetUtil.is_server(self) and Gangs != null:
		var who := player as Player
		Gangs.report(&"source_searched", {"source": &"dumpster",
			"peer": who.peer_id if who != null else 0})
	if NetUtil.is_server(self) and QuestLog != null:
		QuestLog.note_event(&"source_searched", {"source": &"dumpster"})


## The storage window closed on this peer.
func request_loot_closed() -> void:
	if NetUtil.is_server(self):
		_drop_viewer(_local_peer())
	else:
		_rpc_loot_closed.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_loot_closed() -> void:
	if NetUtil.is_server(self):
		_drop_viewer(multiplayer.get_remote_sender_id())


func _drop_viewer(peer: int) -> void:
	_viewers.erase(peer)
	if _viewers.is_empty():
		_set_lid(false)


func _process(delta: float) -> void:
	var moving := false
	if _lid != null:
		var target := 1.0 if _lid_open else 0.0
		if not is_equal_approx(_lid_amount, target):
			moving = true
			_lid_amount = move_toward(_lid_amount, target, delta / LID_SECONDS)
			# The head runs from its hinge toward model -X: a turn about -Z lifts it.
			var angle := deg_to_rad(LID_DEGREES) * ease(_lid_amount, -2.0)
			_lid.basis = _lid_rest * Basis(Vector3.FORWARD, angle)
	if not NetUtil.is_server(self) or _viewers.is_empty():
		if not moving:
			set_process(false)
		return
	_viewer_check -= delta
	if _viewer_check > 0.0:
		return
	_viewer_check = VIEWER_CHECK_SECONDS
	# Left the session or walked off with the window still up.
	for peer: Variant in _viewers.keys():
		if not _in_reach(NetUtil.player_for_peer(int(peer))):
			_viewers.erase(peer)
	if _viewers.is_empty():
		_set_lid(false)


## Server: lift or drop the lid on every peer.
func _set_lid(open: bool) -> void:
	if open == _lid_open:
		return
	_lid_open = open
	set_process(true)
	_lid_sound()
	if multiplayer.multiplayer_peer != null and is_inside_tree():
		_rpc_lid.rpc(open)


## The search sound already covers the lid lifting; only the drop clicks.
func _lid_sound() -> void:
	if not _lid_open:
		Sfx.play_at(&"ui_click", self, -12.0, 0.8)


func _ask_lid() -> void:
	if is_inside_tree() and multiplayer.multiplayer_peer != null:
		_rpc_lid_please.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_lid_please() -> void:
	if NetUtil.is_server(self):
		_rpc_lid.rpc_id(multiplayer.get_remote_sender_id(), _lid_open)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_lid(open: bool) -> void:
	if not NetUtil.from_server(self) or open == _lid_open:
		return
	_lid_open = open
	set_process(true)
	_lid_sound()


func _fill_starter() -> void:
	if not NetUtil.is_server(self) or inventory == null:
		return
	if has_meta(&"build_ghost"):
		return
	_restock_scrap()


func _on_day_changed(day: int) -> void:
	if not NetUtil.is_server(self) or inventory == null:
		return
	if day <= _last_stock_day:
		_last_stock_day = day
		return
	_last_stock_day = day
	if inventory.total_used_slots() > 0 and not holds_player_items():
		return
	_restock_scrap()


func _restock_scrap() -> void:
	_stocking = true
	inventory.clear()
	var piles := randi_range(MIN_PILES, MAX_PILES)
	for _i in piles:
		var id := _pick_loot_id()
		if inventory.add(id, _loot_count(id)) > 0:
			break
	_stocking = false
	_own = _tally()


## Server: something in the slots is more than the bin's own share.
func holds_player_items() -> bool:
	if inventory == null:
		return false
	var now := _tally()
	for id: Variant in now:
		if int(now[id]) > int(_own.get(id, 0)):
			return true
	return false


## Units per item id in the slots (String keys).
func _tally() -> Dictionary:
	var out: Dictionary = {}
	if inventory == null:
		return out
	for row: Dictionary in inventory.slots:
		if row.is_empty():
			continue
		var id := String(row.get("id", ""))
		out[id] = int(out.get(id, 0)) + int(row.get("count", 0))
	return out


## Server: a take lowers the bin's own share; a put (more than it) is left
## over it, so the next day rerolls the bin.
func _on_bin_changed() -> void:
	if _stocking or not NetUtil.is_server(self):
		return
	var now := _tally()
	for id: Variant in _own.keys():
		var have := int(now.get(id, 0))
		if have < int(_own[id]):
			if have <= 0:
				_own.erase(id)
			else:
				_own[id] = have


func to_save_state() -> Dictionary:
	var out := super.to_save_state()
	if inventory != null:
		out["own"] = _own.duplicate()
	return out


func apply_save_state(data: Variant) -> void:
	_stocking = true
	super.apply_save_state(data)
	_stocking = false
	var saved: Variant = (data as Dictionary).get("own", null) if typeof(data) == TYPE_DICTIONARY else null
	if typeof(saved) == TYPE_DICTIONARY:
		_own = {}
		for id: Variant in saved:
			_own[String(id)] = int(saved[id])
	else:
		# Saved before the bin knew its share: only junk-pool items are its own.
		_own = {}
		var now := _tally()
		for id: Variant in now:
			if LOOT_IDS.has(StringName(id)):
				_own[id] = now[id]
	# Never more than what is there.
	_on_bin_changed()


func _pick_loot_id() -> StringName:
	var total := 0
	for w: int in LOOT_WEIGHTS:
		total += w
	var roll := randi_range(1, maxi(total, 1))
	var acc := 0
	for i in LOOT_IDS.size():
		acc += LOOT_WEIGHTS[i]
		if roll <= acc:
			return LOOT_IDS[i]
	return LOOT_IDS[0]


func _loot_count(id: StringName) -> int:
	var span := SCRAP_COUNT if id == &"metal_scrap" else LOOT_COUNT
	return randi_range(span.x, span.y)
