@tool
class_name NpcPath
extends PedestrianPath

## Game sidewalk route. Logic lives in the pedestrian_ai addon.

## Gang from [GangCatalog] that owns this route. Crew waves spawned here join
## that gang. Killing Kastel members costs household respect; Harbour Boys
## have no standing. Empty means the crew is unaffiliated filler.
@export var gang_faction: StringName = &""

const PlayerViews := preload("res://scripts/core/player_views.gd")


## The shared cull points ([method PlayerViews.points], cached per physics
## frame): the opening cinematic's camera stands in for the local player.
func _presence_points() -> PackedVector3Array:
	return PlayerViews.points(get_tree())
