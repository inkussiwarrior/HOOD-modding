class_name ObjectiveTrashCollect
extends GangObjective

## Pick a street trash bag up for the first time ([TrashBag] reports
## `trash_collected` once per bag until it goes down the chute).


func on_event(_spec: Dictionary, event: StringName, _data: Dictionary) -> int:
	return 1 if event == &"trash_collected" else 0
