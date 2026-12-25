class_name ObjectiveAtm
extends GangObjective

## Crack an ATM with a lockpick. One event per machine.


func on_event(_spec: Dictionary, event: StringName, _data: Dictionary) -> int:
	if event != &"atm_cracked":
		return 0
	return 1
