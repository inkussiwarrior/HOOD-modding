class_name ObjectiveTrash
extends GangObjective

## Throw a street trash bag down the chute at the dump. Bags piled at the dump
## itself do not count.


func on_event(_spec: Dictionary, event: StringName, data: Dictionary) -> int:
	if event != &"trash_dumped" or not bool(data.get("pays", true)):
		return 0
	return 1
