class_name ObjectiveBreach
extends GangObjective

## Get inside a [GangZone] on foot. Used for rival flats and back rooms.
## When the zone stands in a resident flat ([method GangZone.flat]), picking
## that flat's door counts as well, so the lock giving is the breach.


func on_event(spec: Dictionary, event: StringName, data: Dictionary) -> int:
	var zone := StringName(spec.get("zone", &""))
	var gang := StringName(spec.get("gang", &""))
	if event == &"door_picked":
		var found := GangZone.find(zone)
		if found == null or (gang != &"" and found.faction != gang):
			return 0
		for door: Node3D in found.flat_doors():
			if ObjectiveDoorPick.matches(door.call(&"doorway_point") as Vector3, data):
				return 1
		return 0
	if event != &"zone_entered":
		return 0
	if zone != &"" and StringName(data.get("zone", &"")) != zone:
		return 0
	if gang != &"" and StringName(data.get("gang", &"")) != gang:
		return 0
	return 1
