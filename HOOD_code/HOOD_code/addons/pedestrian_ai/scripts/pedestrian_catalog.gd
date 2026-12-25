class_name PedestrianCatalog
extends RefCounted

## Named spawn waves the director can drop on a [PedestrianPath].
## `archetype` empty means "use the path's own archetype".

enum Role { SOLO, GROUP, PATROL }

const GROUPS := {
	&"crowd": {
		"role": Role.SOLO,
		"archetype": &"",
		"min": 1,
		"max": 1,
	},
	&"mafia": {
		"role": Role.GROUP,
		"archetype": &"mafia",
		"min": 3,
		"max": 4,
	},
	&"patrol": {
		"role": Role.PATROL,
		"archetype": &"base_cop",
		"min": 2,
		"max": 2,
	},
}


static func has_group(id: StringName) -> bool:
	return GROUPS.has(id)


static func make_wave(id: StringName, fallback_archetype: StringName = &"wanderer") -> Dictionary:
	var spec: Dictionary = GROUPS.get(id, GROUPS[&"crowd"])
	var kind := StringName(spec.get("archetype", &""))
	if kind == &"":
		kind = fallback_archetype
	var low := int(spec.get("min", 1))
	var high := int(spec.get("max", low))
	return {
		"id": id,
		"role": int(spec.get("role", Role.SOLO)),
		"archetype": kind,
		"size": randi_range(low, maxi(low, high)),
	}


static func formation_offset(index: int) -> Vector3:
	match index:
		0:
			return Vector3.ZERO
		1:
			return Vector3(-0.85, 0.0, 0.75)
		2:
			return Vector3(0.85, 0.0, 0.75)
		3:
			return Vector3(0.0, 0.0, 1.55)
		_:
			var row := (index / 2) + 1
			var side := -1.0 if index % 2 == 0 else 1.0
			return Vector3(0.75 * side, 0.0, 0.8 * float(row))
