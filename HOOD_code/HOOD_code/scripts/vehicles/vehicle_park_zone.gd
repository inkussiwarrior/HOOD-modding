class_name VehicleParkZone
extends Area3D

## Place this on a driveway, shop front, or roadside bay.
## Traffic cars that overlap it may stop, and sometimes a driver gets out.

const GROUP := &"vehicle_park_zone"

@export_range(0.0, 1.0, 0.05) var park_chance: float = 0.4
@export var dwell_seconds: Vector2 = Vector2(7.0, 16.0)
## How far the driver wanders while the car waits.
@export var wander_radius: float = 3.5


func _ready() -> void:
	add_to_group(GROUP)
	collision_layer = 0
	collision_mask = 128
	monitoring = true
	monitorable = false
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)


func _on_body_entered(body: Node) -> void:
	if body != null and body.has_method("offer_park_routine"):
		body.call("offer_park_routine", self)


func roll_park() -> bool:
	return randf() <= park_chance


func roll_dwell() -> float:
	return randf_range(dwell_seconds.x, dwell_seconds.y)
