class_name ZakariaCatalog
extends RefCounted

## Zakaria's printer recipes (`station == zakaria` [RecipeData]) and the rules
## his build window and bench share: what a printer takes, what the builder's
## bag holds toward it, and how long the bench runs.

const GROUP := &"zakaria_rack"
const STATION := &"zakaria"
## Real-time seconds a printer sits in the rack before it hits the counter.
const JOB_SECONDS := 90.0
## Parts his bench storage still takes (old saves); building reads the bag.
const ACCEPTED: Array[StringName] = [
	&"circuit_board",
	&"sheet_metal",
	&"metal_scrap",
]


static func job_days() -> float:
	return JOB_SECONDS / GameState.DAY_LENGTH_SECONDS


static func job_progress(done_at: float, started_at: float = -1.0) -> float:
	var start := started_at if started_at >= 0.0 else done_at - job_days()
	var span := done_at - start
	if span <= 0.0001:
		return 1.0
	return clampf((GameState.clock() - start) / span, 0.0, 1.0)


static func accepts(id: StringName) -> bool:
	return id != &"" and ACCEPTED.has(id)


static func recipes() -> Array[RecipeData]:
	var out := ItemDB.recipes_for_station(STATION, 99)
	var order := MoneyPrinterCatalog.printer_ids()
	out.sort_custom(func(a: RecipeData, b: RecipeData) -> bool:
		return order.find(a.output_id) < order.find(b.output_id))
	return out


## Units of [param id] in [param bag] that count toward a build: paid ones
## only, so shelf goods still on the tab build nothing.
static func have(bag: Inventory, id: StringName) -> int:
	return bag.paid_count(id) if bag != null else 0


## [param bag] holds every material [param recipe] takes.
static func can_pay(bag: Inventory, recipe: RecipeData) -> bool:
	if bag == null or recipe == null:
		return false
	var inputs := recipe.get_all_inputs()
	for id: Variant in inputs:
		if have(bag, StringName(id)) < int(inputs[id]):
			return false
	return true


static func find_rack(tree: SceneTree) -> Node:
	if tree == null:
		return null
	var node := tree.get_first_node_in_group(GROUP)
	if node != null:
		return node
	return tree.root.find_child("ZakariasRack", true, false)


static func format_eta(days_left: float) -> String:
	var secs := days_left * GameState.DAY_LENGTH_SECONDS
	if secs <= 0.4:
		return "done"
	var whole := int(ceili(secs))
	var mins := whole / 60
	var rem := whole % 60
	if mins <= 0:
		return "%ds" % maxi(whole, 1)
	if rem <= 0:
		return "%dm" % mins
	return "%dm %ds" % [mins, rem]
