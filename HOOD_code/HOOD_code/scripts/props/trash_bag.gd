class_name TrashBag
extends WorldProp

## Garbage bag placed in the map. Held and thrown like any [WorldProp]. The
## [TrashChute] at the dump eats it ([method server_dump]): it drops out of
## sight under its spot, then comes back the next morning, so the streets
## never run dry and a bag can only be cashed in once a day.

const GROUP := &"trash_bag"
## Where a dumped bag waits, below its spot. Late joiners get this pose from
## the normal [method WorldProp.rpc_request_pose], so no extra sync is needed.
const PARKED_DEPTH := 300.0

## Bags piled up at the dump itself pay nothing when they go down the chute.
@export var pays := true

var dumped := false


func _ready() -> void:
	# Before a save can move it: home is where the map put it.
	capture_spawn()
	super._ready()
	add_to_group(GROUP)
	if not NetUtil.is_server(self):
		return
	if GameState != null and not GameState.day_changed.is_connected(_on_day_changed):
		GameState.day_changed.connect(_on_day_changed)


## Server: the chute swallowed this bag. False when it was already gone.
func server_dump() -> bool:
	if not NetUtil.is_server(self) or dumped:
		return false
	_apply_dumped(true)
	if multiplayer.multiplayer_peer != null:
		_rpc_dumped.rpc(true)
	return true


func _on_day_changed(_day: int) -> void:
	# The world loads under the title screen's offline peer, where every peer
	# counts as the server: a joined client still has this connected and
	# must not answer (its _rpc_dumped reached the host as a refused RPC).
	if not dumped or not NetUtil.is_server(self):
		return
	reset_for_new_game()
	if multiplayer.multiplayer_peer != null:
		_rpc_dumped.rpc(false)


func reset_for_new_game() -> void:
	_apply_dumped(false)
	super.reset_for_new_game()


func apply_carried(carried: bool, peer_id: int = 0) -> void:
	super.apply_carried(carried, peer_id)
	_wake_tick()
	if carried and peer_id > 0 and NetUtil.is_server(self):
		set_meta(&"last_carrier", peer_id)
		# First pick-up since it was last on the street counts as collected.
		if pays and not dumped and not has_meta(&"collected"):
			set_meta(&"collected", true)
			if Gangs != null:
				Gangs.report(&"trash_collected", {"peer": peer_id, "at": global_position})


## A dumped bag waits parked below its spot on purpose ([constant PARKED_DEPTH]).
func _can_be_lost() -> bool:
	return not dumped


func _apply_dumped(on: bool) -> void:
	SaveGame.mark_dirty(self)
	dumped = on
	if not on and has_meta(&"collected"):
		remove_meta(&"collected")
	visible = not on
	var area := get_node_or_null(^"Interact") as Area3D
	if area != null:
		area.collision_layer = 0 if on else 8
	if on:
		collision_layer = 0
		collision_mask = 0
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO
		freeze = true
		if NetUtil.is_server(self):
			global_position = _spawn_xform.origin + Vector3.DOWN * PARKED_DEPTH
			PhysicsUtil.flush_pose(self, false, true)
			set_physics_process(false)
	else:
		restore_collision()
		freeze = not NetUtil.is_server(self)
		_wake_tick()


func _wake_tick() -> void:
	if NetUtil.is_server(self) and not dumped:
		set_physics_process(true)


@rpc("authority", "call_remote", "reliable")
func _rpc_dumped(on: bool) -> void:
	_apply_dumped(on)


func to_save_state() -> Dictionary:
	var row := super.to_save_state()
	if dumped:
		row["dumped"] = true
	return row


func apply_save_state(data: Variant) -> void:
	super.apply_save_state(data)
	if typeof(data) == TYPE_DICTIONARY:
		_apply_dumped(bool((data as Dictionary).get("dumped", false)))
