class_name PedestrianSlot
extends Marker3D

## Standing mark for a talk / dance / group slot.

var is_taken: bool = false
var slot_owner: Node3D = null


func claim(actor: Node3D) -> void:
	is_taken = true
	slot_owner = actor


func reset() -> void:
	is_taken = false
	slot_owner = null
