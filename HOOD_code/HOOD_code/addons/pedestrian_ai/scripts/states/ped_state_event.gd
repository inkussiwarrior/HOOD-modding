class_name PedStateEvent
extends PedestrianState

## Walk to a slot, stand, face the event. Talk clips play on the actor.

var event: PedestrianEvent
var slot: PedestrianSlot
var _arrived := false


func _init(host_event: PedestrianEvent = null, host_slot: PedestrianSlot = null) -> void:
	event = host_event
	slot = host_slot


func enter() -> void:
	if event != null and event.event_finished.is_connected(_on_finished) == false:
		event.event_finished.connect(_on_finished)


func exit() -> void:
	if event != null and event.event_finished.is_connected(_on_finished):
		event.event_finished.disconnect(_on_finished)


func update(delta: float) -> void:
	if event == null or not is_instance_valid(event) or slot == null:
		_done()
		return
	var dest: Vector3 = slot.global_position
	if actor.has_method("ped_walk_toward") and not _arrived:
		_arrived = bool(actor.call("ped_walk_toward", dest, delta, -1.0))
		if not _arrived:
			return
	if event.event_type == PedestrianEvent.EventType.TALK and actor.has_method("ped_begin_talk"):
		actor.call("ped_begin_talk")
	if actor.has_method("ped_stand"):
		actor.call("ped_stand", delta)
	var look_at := event.global_position
	if event.event_type == PedestrianEvent.EventType.TALK:
		look_at = _partner_point()
	if actor.has_method("ped_face"):
		actor.call("ped_face", look_at, delta)


func _partner_point() -> Vector3:
	if event == null:
		return actor.global_position
	for other in event.involved:
		if not is_instance_valid(other):
			continue
		if other != actor and other is Node3D:
			return (other as Node3D).global_position
	return event.global_position


func _on_finished(_ev: PedestrianEvent) -> void:
	_done()


func _done() -> void:
	if actor != null and actor.has_method("ped_leave_event"):
		actor.call("ped_leave_event")
	elif brain != null:
		if actor != null and actor.get("ped_group") != null:
			brain.follow_group()
		else:
			brain.wander()
