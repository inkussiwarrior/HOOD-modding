class_name ObjectiveDeliverItem
extends GangObjective

## Walk a granted item into a [GangZone]. The zone takes what is still owed.


func on_event(spec: Dictionary, event: StringName, data: Dictionary) -> int:
	if event != &"item_delivered":
		return 0
	var zone := StringName(spec.get("zone", &""))
	if zone != &"" and StringName(data.get("zone", &"")) != zone:
		return 0
	var item := StringName(spec.get("item", &""))
	if item != &"" and StringName(data.get("item", &"")) != item:
		return 0
	return maxi(1, int(data.get("count", 1)))
