class_name ObjectiveSearch
extends GangObjective

## Open a listed source (dumpster, ATM) or already hold / craft the parts.


func on_event(spec: Dictionary, event: StringName, data: Dictionary) -> int:
	if event == &"source_searched":
		var sources: Array = spec.get("sources", [])
		if sources.is_empty():
			return 1
		var found := StringName(data.get("source", &""))
		for raw: Variant in sources:
			if StringName(raw) == found:
				return 1
		return 0
	if event == &"item_crafted":
		var made := StringName(data.get("item", &""))
		if made != &"" and made == StringName(spec.get("craft", &"")):
			return 1
		if made == &"circuit_board":
			return 1
	if event == &"item_held":
		var item := StringName(data.get("item", &""))
		for raw: Variant in spec.get("items", []):
			if StringName(raw) == item:
				return 1
	return 0
