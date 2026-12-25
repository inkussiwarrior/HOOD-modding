@tool
class_name MavsTrafficPark
extends Marker3D

## Drop this on a stall, driveway, or curb. Traffic cars that finish a nearby
## road may roll the path's park chance and pull in here.

const GROUP := &"mavs_traffic_park"

@export var dwell_seconds: Vector2 = Vector2(14.0, 40.0)
@export_range(0.0, 1.0, 0.05) var stay_parked_chance: float = 0.55

var occupant: Node = null


func _ready() -> void:
	add_to_group(GROUP)


func is_free() -> bool:
	return occupant == null or not is_instance_valid(occupant)


func occupy(car: Node) -> void:
	occupant = car


func release(car: Node = null) -> void:
	if car == null or occupant == car:
		occupant = null


func roll_dwell() -> float:
	return randf_range(dwell_seconds.x, dwell_seconds.y)


func roll_stay() -> bool:
	return randf() <= stay_parked_chance


