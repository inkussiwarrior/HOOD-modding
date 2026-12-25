class_name ObjectiveCraft
extends GangObjective

## Craft N of an item at a bench. Filter with `item`.


func on_event(spec: Dictionary, event: StringName, data: Dictionary) -> int:
	if event != &"item_crafted":
		return 0
	var item := StringName(spec.get("item", &""))
	if item != &"" and StringName(data.get("item", &"")) != item:
		return 0
	return maxi(1, int(data.get("count", 1)))
