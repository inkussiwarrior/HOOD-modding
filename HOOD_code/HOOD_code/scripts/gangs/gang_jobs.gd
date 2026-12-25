class_name GangJobs
extends RefCounted

## Work handed out by [ContactCatalog] contacts. Finishing a job is how
## household respect goes up — street kills do not.
##
## Every objective row is `{ "kind": ..., "id": ..., "text": ... }` plus
## whatever that kind needs. `id` only has to be unique inside its own job —
## it is the key progress is stored under. Kinds live in [GangObjectives];
## adding a new one is a new script plus one line in that registry.
##
## `respect` is the household gain on turn-in. `grant` is paid straight into
## the bag of whoever hands the job in. Finished jobs sit out `cooldown` days
## (default 1–2) before they show up in dialogue again. Work is never burned:
## dying or dumping the product leaves the job open where you left it.

const JOBS := {
	&"kastel_soldier_atm": {
		"contact": &"kastel_soldier",
		"title": "Light Work",
		"summary": "Crack three BRANK boxes and bring Tino some of the cash. He hands you six picks to start.",
		"objectives": [
			{
				"kind": &"atm",
				"id": &"box",
				"text": "Breach 3 ATMs",
				"count": 3,
			},
		],
		"supply": [{"id": &"lockpick", "count": 6}],
		"turn_in": [{"id": &"dlloral", "count": 30}],
		"respect": 30,
		"grant": [{"id": &"dlloral", "count": 40}],
		"repeatable": true,
	},
	&"kastel_soldier_wheels": {
		"contact": &"kastel_soldier",
		"title": "Hot Wheels",
		"summary": "Steal a car and park it in the Kastel yard.",
		"require_quest": &"intro_tino",
		"objectives": [
			{
				"kind": &"deliver_vehicle",
				"id": &"car",
				"text": "Drop a stolen car at the Kastel yard",
				"zone": &"kastel_dropoff",
				# Yellow pin over the yard's trigger box ([method QuestLog.waypoint_position]).
				"waypoint": &"kastel_yard",
				"mark": "Park here",  # TRANSLATE
				"count": 1,
			},
		],
		"respect": 25,
		"grant": [{"id": &"dlloral", "count": 350}],
		"repeatable": true,
		"cooldown": [1, 1],
	},
	&"kastel_soldier_weed": {
		"contact": &"kastel_soldier",
		"title": "Corner Packs",
		"summary": "Sell three packs. Watch the heat.",
		"require_rank": &"soldier",
		"require_jobs": [&"kastel_soldier_atm", &"kastel_soldier_circuit"],
		"objectives": [
			{
				"kind": &"sell",
				"id": &"packs",
				"text": "Sell weed packs to citizens",
				"item": &"weed_pack",
				"count": 3,
			},
		],
		"supply": [{"id": &"weed_pack", "count": 3}],
		"respect": 30,
		"grant": [{"id": &"dlloral", "count": 50}],
		"repeatable": true,
	},
	&"kastel_soldier_circuit": {
		"contact": &"kastel_soldier",
		"title": "Board Work",
		"summary": "Search dumpsters and ATMs, then craft a circuit board.",
		"objectives": [
			{
				"kind": &"search",
				"id": &"parts",
				"text": "Search dumpsters or ATMs for materials",
				"sources": [&"dumpster", &"atm"],
				"items": [&"sheet_metal", &"electrical_component"],
				"count": 1,
				"waypoints": [&"dumpsters", &"atms"],
			},
			{
				"kind": &"craft",
				"id": &"boards",
				"text": "Craft a circuit board",
				"item": &"circuit_board",
				"count": 1,
				"waypoint": &"crafting_table",
			},
		],
		"respect": 30,
		"grant": [{"id": &"dlloral", "count": 40}],
		"repeatable": true,
	},
	&"kastel_soldier_product": {
		"contact": &"kastel_soldier",
		"title": "Walk It In",
		"summary": "Carry a Family brick into the Kastel yard.",
		"require_rank": &"soldier",
		"require_jobs": [&"kastel_soldier_atm", &"kastel_soldier_circuit"],
		"objectives": [
			{
				"kind": &"deliver_item",
				"id": &"brick",
				"text": "Drop the brick at the Kastel yard",
				"item": &"kastel_product",
				"zone": &"kastel_dropoff",
				"count": 1,
			},
		],
		"supply": [{"id": &"kastel_product", "count": 1}],
		"respect": 30,
		"grant": [{"id": &"dlloral", "count": 60}],
		"repeatable": true,
	},
	&"harbour_soldier_atm": {
		"contact": &"harbour_soldier",
		"gang": &"harbour",
		"title": "Easy Box",
		"summary": "Gut a BRANK machine and bring Nico a cut.",
		"objectives": [
			{
				"kind": &"atm",
				"id": &"box",
				"text": "Breach an ATM",
				"count": 1,
			},
		],
		"turn_in": [{"id": &"dlloral", "count": 30}],
		"respect": 25,
		"grant": [{"id": &"dlloral", "count": 40}],
		"repeatable": true,
	},
	&"harbour_soldier_weed": {
		"contact": &"harbour_soldier",
		"gang": &"harbour",
		"title": "Garage Packs",
		"summary": "Sell three packs around the block.",
		"objectives": [
			{
				"kind": &"sell",
				"id": &"packs",
				"text": "Sell weed packs to citizens",
				"item": &"weed_pack",
				"count": 3,
			},
		],
		"supply": [{"id": &"weed_pack", "count": 3}],
		"respect": 30,
		"grant": [{"id": &"dlloral", "count": 50}],
		"repeatable": true,
	},
	&"harbour_soldier_product": {
		"contact": &"harbour_soldier",
		"gang": &"harbour",
		"title": "Stash Run",
		"summary": "Walk a Harbour brick into their yard.",
		"objectives": [
			{
				"kind": &"deliver_item",
				"id": &"brick",
				"text": "Drop the brick at the Harbour yard",
				"item": &"harbour_product",
				"zone": &"harbour_dropoff",
				"count": 1,
			},
		],
		"supply": [{"id": &"harbour_product", "count": 1}],
		"respect": 30,
		"grant": [{"id": &"dlloral", "count": 60}],
		"repeatable": true,
	},
	&"kastel_sergeant_breach": {
		"contact": &"kastel_sergeant",
		"title": "Knock on Their Door",
		"summary": "Breach the Harbour flat and drop one Harbour Boy.",
		"objectives": [
			{
				"kind": &"breach",
				"id": &"door",
				"text": "Breach the Harbour flat",
				"zone": &"harbour_flat",
				"waypoint": &"harbour_flat",
				"count": 1,
			},
			{
				"kind": &"kill",
				"id": &"hit",
				"text": "Drop a Harbour Boy",
				"gang": &"harbour",
				"count": 1,
			},
		],
		"respect": 50,
		"grant": [{"id": &"dlloral", "count": 200}],
		"repeatable": true,
	},
	## Bones buys full jars in bulk ([BulkOrder]): the count, the price and
	## the deadline are agreed in his dialogue and stored on the taken job,
	## the hand-in pays them ([method Gangs.server_bulk_hand_in]). A missed
	## deadline calls the order off. Replaced his car job (Off the Ledger).
	&"kastel_dealer_bulk": {
		"contact": &"kastel_dealer",
		"title": "Bulk Order",
		"summary": "Bones buys jars in bulk. Bring the whole count before the deadline.",
		"bulk": true,
		"objectives": [
			{
				"kind": &"bulk_jars",
				"id": &"jars",
				"text": "Fill jars at the packaging station",
				"waypoint": &"canabis_packaging",
			},
			{
				"kind": &"bulk_jars",
				"id": &"bones",
				"text": "Bring them to Bones",
				"waypoint": &"bones",
			},
		],
		"respect": 45,
		"repeatable": true,
		"cooldown": [1, 1],
	},
	## Dedan's Clear the Waterline (`kastel_leader_sweep`) was cut in 0.14.20:
	## a save holding it active or done just drops it ([method Gangs.from_save_dict]).
}


static func job(id: StringName) -> Dictionary:
	return JOBS.get(id, {})


static func job_ids() -> Array:
	return JOBS.keys()


static func has_job(id: StringName) -> bool:
	return JOBS.has(id)


static func contact_of(id: StringName) -> StringName:
	return StringName(job(id).get("contact", &""))


static func title(id: StringName) -> String:
	return String(job(id).get("title", "Job"))


static func summary(id: StringName) -> String:
	return String(job(id).get("summary", ""))


static func objectives(id: StringName) -> Array:
	return job(id).get("objectives", [])


static func respect(id: StringName) -> int:
	return int(job(id).get("respect", 0))


static func grants(id: StringName) -> Array:
	return job(id).get("grant", [])


## Handed to whoever takes the job — packs, bricks, tools.
static func supply(id: StringName) -> Array:
	return job(id).get("supply", [])


## Taken out of the bag on turn-in. Used for "bring me the cash".
static func turn_in(id: StringName) -> Array:
	return job(id).get("turn_in", [])


static func repeatable(id: StringName) -> bool:
	return bool(job(id).get("repeatable", false))


static func require_quest(id: StringName) -> StringName:
	return StringName(job(id).get("require_quest", &""))


static func require_rank(id: StringName) -> StringName:
	return StringName(job(id).get("require_rank", &""))


static func require_jobs(id: StringName) -> Array:
	return job(id).get("require_jobs", [])


## Inclusive day span after a finish before the job can be offered again.
static func cooldown_span(id: StringName) -> Vector2i:
	var raw: Variant = job(id).get("cooldown", [1, 2])
	if typeof(raw) == TYPE_VECTOR2I:
		var span: Vector2i = raw
		return Vector2i(maxi(1, span.x), maxi(span.x, span.y))
	if typeof(raw) == TYPE_ARRAY:
		var row: Array = raw
		var lo := 1 if row.is_empty() else maxi(1, int(row[0]))
		var hi := lo if row.size() < 2 else maxi(lo, int(row[1]))
		return Vector2i(lo, hi)
	var days := maxi(1, int(raw))
	return Vector2i(days, days)


static func roll_cooldown(id: StringName) -> int:
	var span := cooldown_span(id)
	return randi_range(span.x, span.y)


## A bulk jar order ([BulkOrder]): terms agreed in dialogue, a deadline,
## paid on the hand-in instead of `grant`.
static func is_bulk(id: StringName) -> bool:
	return bool(job(id).get("bulk", false))


static func gang_of(id: StringName) -> StringName:
	var gang := StringName(job(id).get("gang", &""))
	if gang != &"":
		return gang
	return ContactCatalog.gang_of(contact_of(id))


