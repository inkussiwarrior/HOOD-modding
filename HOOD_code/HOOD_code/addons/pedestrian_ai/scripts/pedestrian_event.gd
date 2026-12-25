class_name PedestrianEvent
extends Area3D

## World event peds can join. Talk and group-walk are assigned by the
## director; CHASE is the hook for a later WANTED sweep.

enum EventType { NONE, TALK, GROUP_WALK, DANCE, CHASE }

signal event_finished(event: PedestrianEvent)

@export var event_priority: int = 1
@export var event_radius: float = 8.0
@export var inner_radius: float = 0.9
@export var event_lifetime: float = 10.0
@export var event_max_slots: int = 2
@export var event_type: EventType = EventType.NONE

var event_owner: Node3D = null
var involved: Array = []
var slots: Array[PedestrianSlot] = []

var _shape: SphereShape3D
var _done := false


func _ready() -> void:
	top_level = true
	monitoring = event_type == EventType.DANCE or event_type == EventType.CHASE
	monitorable = false
	collision_layer = 0
	collision_mask = 4
	_shape = SphereShape3D.new()
	_shape.radius = event_radius
	var col := CollisionShape3D.new()
	col.shape = _shape
	add_child(col)
	if slots.is_empty():
		match event_type:
			EventType.TALK:
				build_talk_slots()
			EventType.DANCE:
				build_circle_slots()
			EventType.CHASE:
				pass
			_:
				build_circle_slots()
	if event_lifetime > 0.05:
		get_tree().create_timer(event_lifetime).timeout.connect(finish)


func build_talk_slots() -> void:
	_clear_slots()
	var a := PedestrianSlot.new()
	a.position = Vector3(-inner_radius, 0.0, 0.0)
	var b := PedestrianSlot.new()
	b.position = Vector3(inner_radius, 0.0, 0.0)
	_add_slot(a)
	_add_slot(b)


func build_circle_slots() -> void:
	_clear_slots()
	var n := maxi(event_max_slots, 1)
	for i in n:
		var angle := TAU * (float(i) / float(n))
		var slot := PedestrianSlot.new()
		slot.position = Vector3(cos(angle), 0.0, sin(angle)) * inner_radius
		_add_slot(slot)


func take_slot(actor: Node3D) -> PedestrianSlot:
	_prune_involved()
	if actor != null and is_instance_valid(actor) and not involved.has(actor):
		involved.append(actor)
	for slot in slots:
		if not slot.is_taken:
			slot.claim(actor)
			return slot
	return null


func release(actor: Node3D) -> void:
	involved.erase(actor)
	_prune_involved()
	for slot in slots:
		if is_instance_valid(slot) and slot.slot_owner == actor:
			slot.reset()


func finish() -> void:
	if _done:
		return
	_done = true
	event_finished.emit(self)
	for actor in _living_involved():
		if actor.has_method("ped_leave_event"):
			actor.call("ped_leave_event")
	involved.clear()
	queue_free()


func _living_involved() -> Array[Node]:
	var living: Array[Node] = []
	for i in involved.size():
		var actor = involved[i]
		if is_instance_valid(actor):
			living.append(actor)
	return living


func _prune_involved() -> void:
	involved = _living_involved()


func _add_slot(slot: PedestrianSlot) -> void:
	slots.append(slot)
	add_child(slot)


func _clear_slots() -> void:
	for slot in slots:
		if is_instance_valid(slot):
			slot.queue_free()
	slots.clear()
