class_name GangObjective
extends RefCounted

## Base class for one kind of gang job objective.
##
## Handlers are stateless on purpose: progress is a plain integer stored on
## [Gangs] (and therefore replicated and saved for free). A handler only says
## how much an event is worth and how the row reads.
##
## To add a kind: new script here extending this class, then one line in
## [GangObjectives].


## How many events finish this row.
func target(spec: Dictionary) -> int:
	return maxi(1, int(spec.get("count", 1)))


## Progress this event is worth. 0 means the event is not for this objective.
func on_event(_spec: Dictionary, _event: StringName, _data: Dictionary) -> int:
	return 0


## Tracker / tree row text.
func text(spec: Dictionary, have: int) -> String:
	var label := String(spec.get("text", "Objective"))
	var goal := target(spec)
	if goal <= 1:
		return label
	return "%s  %d/%d" % [label, mini(have, goal), goal]


## True when this row is satisfied.
func is_done(spec: Dictionary, have: int) -> bool:
	return have >= target(spec)
