class_name ObjectiveKill
extends GangObjective

## Kill N people. Filter with `gang`, `archetype`, or `contact`.
##
## Only counts kills the player is responsible for. Contacts are skipped
## unless the row names one, so "take out their crew" never counts a boss.


func on_event(spec: Dictionary, event: StringName, data: Dictionary) -> int:
	if event != &"npc_killed":
		return 0
	if StringName(data.get("source", &"")) != &"player":
		return 0
	var gang := StringName(spec.get("gang", &""))
	if gang != &"" and StringName(data.get("gang", &"")) != gang:
		return 0
	var archetype := StringName(spec.get("archetype", &""))
	if archetype != &"" and StringName(data.get("archetype", &"")) != archetype:
		return 0
	var want_contact := StringName(spec.get("contact", &""))
	if StringName(data.get("contact", &"")) != want_contact:
		return 0
	return 1
