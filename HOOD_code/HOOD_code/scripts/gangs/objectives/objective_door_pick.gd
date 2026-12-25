class_name ObjectiveDoorPick
extends GangObjective

## Pick open lockpick-only doors. `doors`: the doors that count ([x, y, z]
## each, [method SwingDoor.doorway_point]); without it any picked door counts.
## One event per door.

const MATCH_RADIUS := 1.5
## Pins saved before doorway points were door origins (a room cell's centre,
## shared by every door of that cell): those only match an exact origin.
const ORIGIN_MATCH := 0.05


func on_event(spec: Dictionary, event: StringName, data: Dictionary) -> int:
	if event != &"door_picked":
		return 0
	var doors: Array = spec.get("doors", [])
	if doors.is_empty():
		return 1
	for raw: Variant in doors:
		var a: Array = raw
		if matches(Vector3(float(a[0]), float(a[1]), float(a[2])), data):
			return 1
	return 0


## True when the [code]door_picked[/code] report [param data] is the door
## pinned at [param pin].
static func matches(pin: Vector3, data: Dictionary) -> bool:
	var at: Vector3 = data.get("at", Vector3.INF)
	var origin: Vector3 = data.get("origin", Vector3.INF)
	return pin.distance_to(at) <= MATCH_RADIUS or pin.distance_to(origin) <= ORIGIN_MATCH
