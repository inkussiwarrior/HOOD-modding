class_name PedStateWander
extends PedestrianState

## Solo sidewalk walk. Route idle / reverse lives on the actor.


func update(delta: float) -> void:
	if actor != null and actor.has_method("ped_tick_route"):
		actor.call("ped_tick_route", delta)
