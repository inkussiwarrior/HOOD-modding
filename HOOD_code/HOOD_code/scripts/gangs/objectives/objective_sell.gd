class_name ObjectiveSell
extends GangObjective

## Sell N of an item on the street. Filter with `item`.


func on_event(spec: Dictionary, event: StringName, data: Dictionary) -> int:
	if event != &"item_sold":
		return 0
	var item := StringName(spec.get("item", &""))
	if item != &"" and StringName(data.get("item", &"")) != item:
		return 0
	return maxi(1, int(data.get("count", 1)))
