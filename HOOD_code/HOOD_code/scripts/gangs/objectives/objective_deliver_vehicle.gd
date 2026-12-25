class_name ObjectiveDeliverVehicle
extends GangObjective

## Park a car inside a [GangZone] with `zone_kind = DROPOFF`. The same car
## does not pay twice — the zone reports each vehicle once.


func on_event(spec: Dictionary, event: StringName, data: Dictionary) -> int:
	if event != &"vehicle_delivered":
		return 0
	var zone := StringName(spec.get("zone", &""))
	if zone != &"" and StringName(data.get("zone", &"")) != zone:
		return 0
	var gang := StringName(spec.get("gang", &""))
	if gang != &"" and StringName(data.get("gang", &"")) != gang:
		return 0
	return 1
