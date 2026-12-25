class_name FurnitureCatalog
extends RefCounted

## Tabs on the furniture vendor and the home build-mode SHOP row. Order here is
## the shelf order. `glyph` is the [HubTile] glyph of the build-mode tile.
## Small families share a tab (chairs with desks and tables, cabinets with
## shelves) so the build-mode row stays short.
const TABS: Array[Dictionary] = [
	{"id": &"all", "label": "All", "glyph": &"grid"},
	{"id": &"couches", "label": "Couches & Beds", "glyph": &"couch"},
	{"id": &"tables", "label": "Chairs & Tables", "glyph": &"chair"},
	{"id": &"storage", "label": "Cabinets & Shelves", "glyph": &"cabinet"},
	{"id": &"kitchen", "label": "Kitchen", "glyph": &"stove"},
	{"id": &"lights", "label": "Lights & Tech", "glyph": &"lamp"},
	{"id": &"decor", "label": "Decor", "glyph": &"painting"},
]

const GROUPS: Dictionary = {
	&"couches": [
		&"couch", &"armchair", &"couch_large", &"couch_pattern",
		&"bed",
	],
	&"tables": [
		&"conference_chair", &"chair_3", &"chair_4",
		&"desk1", &"desk1_alt3",
		&"table", &"table_2", &"table_3",
		&"table_small", &"table_small_2", &"table_small_3",
		&"billiard_table",
	],
	&"storage": [
		&"file_cabinet_largest", &"file_cabinet_small", &"drawer",
		&"sideboard_large", &"sideboard_doors", &"sideboard_small",
		&"cabinet_big", &"cabinet_sink", &"cabinet_low", &"cabinet_high",
		&"shelf_unit", &"shelf_unit_tall",
	],
	&"kitchen": [
		&"fridge", &"oven", &"coffee_machine", &"water_cooler",
		&"stove", &"microwave", &"prep_table", &"stool_red", &"cash_register",
		&"frying_pan", &"stockpot",
	],
	&"lights": [
		&"cozy_lantern", &"lamp", &"radio",
	],
	# Posters and paintings (wall only), rugs (floor covers), plants.
	&"decor": [
		&"poster_01", &"poster_02", &"poster_03",
		&"painting_1", &"painting_2", &"painting_3", &"painting_4", &"painting_5",
		&"rug_shag", &"rug_persian", &"rug_stripe", &"rug_round", &"rug_doormat",
		&"carpet_1", &"carpet_2", &"carpet_3", &"carpet_4", &"carpet_5", &"carpet_6",
		&"plant", &"plant_2", &"plant_3", &"whiteboard",
	],
}


## [HubTile] glyph of the tab [param tab] ("box" when it has none).
static func glyph_of(tab: StringName) -> StringName:
	for row: Dictionary in TABS:
		if StringName(row["id"]) == tab:
			return StringName(row.get("glyph", &"box"))
	return &"box"


static func all_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for tab: Dictionary in TABS:
		var id := StringName(tab["id"])
		if id == &"all":
			continue
		for item_id: StringName in ids_for(id):
			if not out.has(item_id):
				out.append(item_id)
	return out


static func ids_for(tab: StringName) -> Array[StringName]:
	if tab == &"all" or tab == &"":
		return all_ids()
	var listed: Variant = GROUPS.get(tab, [])
	var out: Array[StringName] = []
	if listed is Array:
		for entry: Variant in listed:
			out.append(StringName(entry))
	return out


static func narrow(stock: Array[StringName], tab: StringName) -> Array[StringName]:
	if tab == &"all" or tab == &"":
		return stock
	var allowed := ids_for(tab)
	var out: Array[StringName] = []
	for id: StringName in allowed:
		if stock.has(id):
			out.append(id)
	return out
