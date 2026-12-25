class_name RecipeData
extends Resource

## A two-input crafting recipe for the basic crafting table.
## Extra inputs can be added later via [member extra_inputs] without breaking
## existing recipes or the UI.

@export_group("Identity")
@export var id: StringName = &""
@export var display_name: String = ""
@export_multiline var description: String = ""

@export_group("Inputs")
@export var input_a_id: StringName = &""
@export_range(1, 99) var input_a_count: int = 1
@export var input_b_id: StringName = &""
@export_range(1, 99) var input_b_count: int = 1
## Optional additional requirements, as { "item_id": count }.
@export var extra_inputs: Dictionary = {}

@export_group("Output")
@export var output_id: StringName = &""
@export_range(1, 99) var output_count: int = 1

@export_group("Gating")
## Recipe is hidden until the player has paid enough bills to reach this tier.
@export_range(0, 10) var unlock_tier: int = 0
## Seconds the table spends crafting. 0 is instant.
@export var craft_time: float = 1.2
## Which workstation can run this. "crafting_table" is the starter bench.
@export var station: StringName = &"crafting_table"


## Returns all inputs merged into a single { id: count } dictionary.
func get_all_inputs() -> Dictionary:
	var result: Dictionary = {}
	if input_a_id != &"":
		result[input_a_id] = result.get(input_a_id, 0) + input_a_count
	if input_b_id != &"":
		result[input_b_id] = result.get(input_b_id, 0) + input_b_count
	for key: Variant in extra_inputs:
		var k := StringName(key)
		result[k] = result.get(k, 0) + int(extra_inputs[key])
	return result


func is_valid() -> bool:
	return id != &"" and output_id != &"" and input_a_id != &""
