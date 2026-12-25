class_name PedestrianBrain
extends Node

## Small state host living on an [Npc]. The body still owns ragdoll,
## dialogue, health, and replication.

var actor: Node
var current: PedestrianState


func setup(host: Node) -> void:
	actor = host
	change_state(PedStateWander.new())


func tick(delta: float) -> void:
	if current != null:
		current.update(delta)


func change_state(next: PedestrianState) -> void:
	if current != null:
		current.exit()
	current = next
	if current == null:
		return
	current.actor = actor
	current.brain = self
	current.enter()


func wander() -> void:
	change_state(PedStateWander.new())


func follow_group() -> void:
	change_state(PedStateGroup.new())


func join_event(event: PedestrianEvent, slot: PedestrianSlot) -> void:
	change_state(PedStateEvent.new(event, slot))
