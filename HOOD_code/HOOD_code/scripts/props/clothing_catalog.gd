class_name ClothingCatalog
extends RefCounted

## Clothing vendor shelf: tabs, which item goes on which tab, and the shared
## photo-sheet materials every clothing GLB is drawn with. Reach it through
## `preload("res://scripts/props/clothing_catalog.gd")` (same as FurnitureCatalog)
## so scripts still parse before the editor refreshes its class cache.
##
## Every piece is sold as modelled: its colour is its texture (no tints, no
## colour picker). Worn strings from older saves may still carry "@color"
## suffixes ("1:fedora@maroon"); [method worn_pieces] and [method key_item]
## drop them.

## Shop tabs, in order. [code]glyph[/code] is the [method HubTile.paint_glyph]
## drawn on the tab tile; [code]slots[/code] is what lands on it.
const TABS: Array[Dictionary] = [
	{"id": &"all", "label": "All", "glyph": &"grid"},
	{"id": &"hats", "label": "Hats", "glyph": &"cap"},
	{"id": &"body", "label": "Body", "glyph": &"shirt"},
	{"id": &"pants", "label": "Pants", "glyph": &"pants"},
	{"id": &"gloves", "label": "Gloves", "glyph": &"glove"},
	{"id": &"boots", "label": "Boots", "glyph": &"shoe"},
	{"id": &"extras", "label": "Glasses & Masks", "glyph": &"glasses"},
]

## Tab -> item ids, in shelf order (everyday first, then the fancy and the
## silly). Every id's [member ItemData.armor_slot] matches its tab
## ([constant TAB_SLOTS]).
const GROUPS: Dictionary = {
	&"hats": [
		&"beanie", &"beanie_pompom", &"baseball_cap", &"bucket_hat", &"bandana", &"headband",
		&"sun_visor", &"beret", &"fedora", &"cowboy_hat", &"top_hat", &"ushanka", &"police_hat",
		&"hard_hat", &"fur_cossack_hat", &"coonskin_cap", &"leopard_pimp_hat", &"crown",
		&"pirate_hat", &"viking_helmet", &"sombrero", &"wizard_hat", &"jester_hat", &"shark_hat",
		&"chicken_hat", &"frog_hat", &"cat_ears", &"bunny_ears", &"cheesehead", &"watermelon_hat",
		&"chef_hat", &"party_hat", &"santa_hat", &"fez", &"propeller_beanie", &"tinfoil_hat",
		&"saucepan_hat", &"bucket_head", &"traffic_cone", &"cardboard_box", &"paper_bag",
	],
	&"body": [
		&"tee_tie_dye", &"tee_skull", &"tee_tiger", &"tee_wave", &"tee_scream",
		&"tee_franklin", &"tee_rhino", &"tee_rooster", &"tee_chat_noir", &"long_sleeve_white",
		&"hawaiian_shirt", &"flannel_red", &"flannel_green",
		&"inmate_top", &"turtleneck", &"sweater_cable", &"sweater_nordic", &"hoodie", &"hoodie_up",
		&"track_jacket_red", &"denim_jacket", &"puffer_vest", &"jacket", &"bomber_jacket",
		&"puffer_jacket", &"trench_coat", &"suit_jacket_brown", &"suit_jacket_black",
		&"suit_jacket_navy", &"suit_jacket_grey_plaid", &"suit_jacket_tan_plaid",
		&"fur_coat_leopard",
	],
	&"pants": [
		&"jean_shorts_light", &"cargo_shorts_camo", &"inmate_pants", &"sweatpants_grey",
		&"track_pants_red", &"khakis", &"chinos_olive", &"cargo_pants_camo", &"jeans_light",
		&"jeans_dark", &"jeans_black", &"corduroy_brown", &"trousers_white", &"tartan_pants_punk",
		&"suit_pants_brown", &"suit_pants_black", &"suit_pants_navy", &"suit_pants_grey_plaid",
		&"suit_pants_tan_plaid",
	],
	&"gloves": [
		&"nitrile_gloves", &"rubber_gloves", &"oven_mitts", &"fingerless_knit", &"mittens_striped",
		&"work_gloves", &"skeleton_gloves", &"camo_gloves", &"fingerless_biker",
		&"dress_gloves_white", &"tactical_gloves", &"driving_gloves", &"leather_gloves",
		&"boxing_gloves", &"leopard_gloves", &"gold_gloves",
	],
	&"boots": [
		&"sneakers_black", &"sneakers_white", &"sneakers_red", &"boots_black", &"boots_suede",
		&"dress_shoes_tan", &"dress_shoes_brown", &"dress_shoes_black",
	],
	&"extras": [
		&"sunglasses", &"visor_green", &"ski_mask_camo", &"robber_mask",
	],
}

## Tab -> the [enum ItemData.ArmorSlot]s its pieces are worn on.
const TAB_SLOTS: Dictionary = {
	&"hats": [ItemData.ArmorSlot.HEAD],
	&"body": [ItemData.ArmorSlot.BODY],
	&"pants": [ItemData.ArmorSlot.LEGS],
	&"gloves": [ItemData.ArmorSlot.GLOVES],
	&"boots": [ItemData.ArmorSlot.BOOTS],
	&"extras": [ItemData.ArmorSlot.GLASSES, ItemData.ArmorSlot.MASK],
}

## The character creator's free starter pieces, three per slot tab, in tile
## order ([CharacterCreatorWindow]). Each fits both bodies. On confirm the host
## wears the picked ones ([method starter_ids], [method Player.server_wear_starter]).
const STARTER: Dictionary = {
	&"hats": [&"baseball_cap", &"beanie", &"bucket_hat"],
	&"body": [&"hoodie", &"flannel_red", &"denim_jacket"],
	&"pants": [&"jeans_dark", &"sweatpants_grey", &"khakis"],
	&"boots": [&"sneakers_white", &"sneakers_black", &"boots_black"],
}

## One shared StandardMaterial3D per photo sheet (nearest filtering, both
## sides drawn): `Materials/<Sheet>.tres` over `Textures/<Sheet>.png`. The
## clothing `.glb.import`s map their `M_<Sheet>` material onto it
## (`_subresources` external material), so every worn piece, display and
## icon shares one material per sheet.
const MATERIAL_DIR := "res://assets/Clothing/Materials"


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


## The starter pieces in [param raw] (comma-separated item ids from the
## creator): only [constant STARTER] ids, one per slot, unknown ids dropped.
static func starter_ids(raw: String) -> Array[StringName]:
	var out: Array[StringName] = []
	var slots: Dictionary = {}
	for part: String in raw.split(",", false):
		var id := StringName(part.strip_edges())
		var listed := false
		for tab: Variant in STARTER:
			listed = listed or (STARTER[tab] as Array).has(id)
		var item := ItemDB.get_item(id) if listed else null
		if item == null or not item.is_armor() or slots.has(int(item.armor_slot)):
			continue
		slots[int(item.armor_slot)] = true
		out.append(id)
	return out


## The tab [param item_id] is listed on (&"" when it is not clothing).
static func tab_of(item_id: StringName) -> StringName:
	for tab: Variant in GROUPS.keys():
		if (GROUPS[tab] as Array).has(item_id):
			return StringName(tab)
	return &""


# --------------------------------------------------------------------------
# Worn string ("1:fedora,2:hoodie,5:body_vest") -> CharacterVisual pieces
# --------------------------------------------------------------------------

## Pieces for [method CharacterVisual.set_worn_pieces], in slot order. Shared by
## the in-game player and the title-screen character so both dress alike.
## Each piece goes on its item's own slot, whatever slot the string named (an
## old save's "1:robber_mask" is worn on the mask slot now); old "@color"
## suffixes are ignored.
static func worn_pieces(raw: String) -> Array:
	var ids: Dictionary = {}
	for part: String in raw.split(",", false):
		var bits := part.split(":", false, 1)
		if bits.size() != 2 or bits[1] == "":
			continue
		var id := key_item(bits[1])
		var item := ItemDB.get_item(id)
		if item == null or item.armor_scene == null or not item.is_armor():
			continue
		ids[int(item.armor_slot)] = item
	var out: Array = []
	for slot: int in ItemData.WORN_SLOTS:
		if not ids.has(slot):
			continue
		var item: ItemData = ids[slot]
		out.append({
			"slot": StringName(str(slot)),
			"scene": item.armor_scene,
			"bone": item.armor_bone_name(),
			"tint": Color.WHITE,
		})
	return out


## Item id of a worn-string entry or a basket key: "fedora", or an old
## coloured "fedora@maroon".
static func key_item(key: Variant) -> StringName:
	return StringName(String(key).get_slice("@", 0))


# --------------------------------------------------------------------------
# Sheet materials
# --------------------------------------------------------------------------

## The shared material for a clothing surface named [param material_name]
## ("M_Sheet_Denim", "Sheet_Denim"), or null when it is not a clothing sheet.
static func sheet_material(material_name: String) -> Material:
	var sheet := material_name.trim_prefix("M_")
	if not sheet.begins_with("Sheet_"):
		return null
	var path := MATERIAL_DIR.path_join(sheet + ".tres")
	if not ResourceLoader.exists(path):
		return null
	return load(path) as Material
