class_name CompassCatalog
extends RefCounted

## Places of interest for the HUD compass and the map ([MapWindow]), and how
## each one is drawn ([method paint_poi]). Data-driven: a vendor NPC gets its
## icon from its archetype ([constant SOURCES]; any other `*_vendor` falls
## back to the shop glyph), a gang contact shows their head picture
## ([ContactPortrait], or [method ContactCatalog.icon_path]), ATMs the ATM
## icon, the household's property its kind's glyph ([constant
## PROPERTY_GLYPHS]: flat, whole building, garage), and the player an arrow
## pointing the way they look. On the map a shop the crew bought ([method
## Stores.owned]) carries a small green OWNED tag, one that pays the Kastel
## protection a yellow EXTORTED ([method shop_tag]); owned property carries
## the same OWNED. Places the player marked on the map ([PlaceMarks]) join the
## compass at any range, drawn with the marker halo ([method paint_poi]
## `marked`). Append a row to [constant SOURCES] (or call
## [method register]) for a new kind; no other code changes.
##
## Source keys:
##   id          StringName — unique kind
##   group       StringName — scene group to scan
##   archetype   StringName — optional Npc.archetype filter
##   color       Color      — ring / glyph tint
##   glyph       StringName — [method HubTile.paint_glyph] kind
##   icon        String     — texture path, drawn instead of the glyph
##   near / far  float      — compass: metres at full opacity / where it is gone
##   label       String     — map tooltip role (and name, unless `title` is set)

const SHAPE_DIAMOND := &"diamond"
const SHAPE_SQUARE := &"square"
const SHAPE_ICON := &"icon"

## Compass 0° / North. Matches the map bake (top of the PNG is min Z).
const NORTH := Vector3(0.0, 0.0, -1.0)

## The compass only shows a place once you are this close (quest pins
## always show). Keeps the strip clear in town.
const POI_NEAR := 8.0
const POI_FAR := 20.0
## At most this many places on the compass at once (nearest first).
const COMPASS_MAX := 4

const ATM_ICON := "res://assets/UI/Item_Icons/job_atm.png"
const SKATE_ICON := "res://assets/UI/Item_Icons/skateboard.png"
const SALVAGE_YARD := &"salvage_yard"
const SHOP_COLOR := Color(0.86, 0.86, 0.88)
## [method shop_tag] values: what the crew holds a shop by.
const TAG_OWNED := &"owned"
const TAG_EXTORTED := &"extorted"
const PLAYER_COLOR := Color(0.88, 0.64, 0.24)
const PEER_COLOR := Color(0.35, 0.55, 0.95)
## Ring of every owned property pin (the owner plates' green, [constant
## RealEstate.SIGN_COLOR]).
const FLAT_COLOR := Color(0.36, 0.86, 0.56)
## Map / compass kind of an owned property's mark.
const PROPERTY := &"property"
## Listing kind -> [method HubTile.paint_glyph] kind and the tip's role word.
const PROPERTY_GLYPHS: Dictionary = {&"flat": &"house", &"building": &"block", &"garage": &"garage"}
## The role words take [constant ROLE_CONTEXT] ("Flat" alone is also a mouth shape).
const PROPERTY_ROLES: Dictionary = {&"flat": "Flat", &"building": "Building", &"garage": "Garage"}  # MSGCTXT: property
const ROLE_CONTEXT := &"property"
## Map / compass kind of an owned car's mark ([method owned_car_marks]).
const OWNED_CAR := &"owned_car"
## Ring and glyph of a car the local player bought: the theme's white, apart
## from every coloured place ring. A crewmate's purchase is the same pin dimmed.
const CAR_COLOR := Color(0.95, 0.95, 0.95)
const CREW_CAR_COLOR := Color(0.58, 0.58, 0.6)
## Compass: an owned car shows from this far (faded from [constant POI_NEAR]).
const CAR_FAR := 60.0
## A car the local player stands this close to (flat m) has no compass mark.
const CAR_NEAR_HIDE := 3.5
## A contact's head picture spans this many radii (cut to the disc, [method
## _paint_face]) over this many polygon sides.
const FACE_SCALE := 1.7
const FACE_SIDES := 28
## A marked place's halo reaches this far past its disc (px, [method paint_poi]).
const MARK_HALO := 3.8
## Disc behind every icon.
const DISC := Color(0.11, 0.11, 0.12, 0.94)
const DISC_RIM := Color(0.02, 0.02, 0.03, 0.95)

const SOURCES: Array[Dictionary] = [
	{"id": &"gaimania_zakaria", "group": Npc.GROUP, "archetype": &"gaimania_zakaria",
		"color": Color(0.78, 0.42, 0.86), "glyph": &"wrench", "label": "Zakaria"},
	{"id": &"gas_vendor", "group": Npc.GROUP, "archetype": &"gas_vendor",
		"color": Color(0.95, 0.62, 0.22), "glyph": &"pump", "label": "Gas station"},
	{"id": &"grocery_vendor", "group": Npc.GROUP, "archetype": &"grocery_vendor",
		"color": Color(0.36, 0.78, 0.44), "glyph": &"shop", "label": "Grocery"},
	{"id": &"hardware_vendor", "group": Npc.GROUP, "archetype": &"hardware_vendor",
		"color": Color(0.32, 0.72, 0.82), "glyph": &"workbench", "label": "Hardware"},
	{"id": &"furniture_vendor", "group": Npc.GROUP, "archetype": &"furniture_vendor",
		"color": Color(0.82, 0.58, 0.36), "glyph": &"shop", "label": "Furniture"},
	{"id": &"clothing_vendor", "group": Npc.GROUP, "archetype": &"clothing_vendor",
		"color": Color(0.86, 0.42, 0.62), "glyph": &"cap", "label": "Clothing"},
	{"id": &"skate_vendor", "group": Npc.GROUP, "archetype": &"skate_vendor",
		"color": Color(0.96, 0.42, 0.22), "icon": SKATE_ICON, "label": "Skate shop",
		"shop": "Curb Kings"},
	{"id": &"pawn_vendor", "group": Npc.GROUP, "archetype": &"pawn_vendor",
		"color": Color(0.95, 0.76, 0.3), "glyph": &"bag", "label": "Pawn shop", "shop": "Pawn Shop"},  # TRANSLATE
	{"id": &"gun_vendor", "group": Npc.GROUP, "archetype": &"gun_vendor",
		"color": Color(0.86, 0.28, 0.24), "glyph": &"gun", "label": "Gun shop"},
	{"id": &"blackmarket_vendor", "group": Npc.GROUP, "archetype": &"blackmarket_vendor",
		"color": Color(0.62, 0.12, 0.12), "glyph": &"gun", "title": "BLACK MARKET",
		"label": "Black market"},
	{"id": &"pizza_vendor", "group": Npc.GROUP, "archetype": &"pizza_vendor",
		"color": Color(0.98, 0.78, 0.26), "glyph": &"pizza", "label": "Pizzeria"},
	{"id": &"gardener", "group": Npc.GROUP, "archetype": &"gardener",
		"color": Color(0.42, 0.78, 0.38), "glyph": &"leaf", "label": "The Gardener"},
	# Spin Cycle's manager: a Turf business whose keeper is no `*_vendor`.
	{"id": &"laundromat_manager", "group": Npc.GROUP, "archetype": &"laundromat_manager",
		"color": Color(0.70, 0.66, 1.0), "glyph": &"washer", "label": "Laundromat"},
	{"id": &"car_vendor", "group": Npc.GROUP, "archetype": &"car_vendor",
		"color": Color(0.30, 0.82, 0.74), "glyph": &"wheel", "label": "Car dealer",
		"shop": "Second Gear Motors"},
	{"id": &"car_customize_bay", "group": &"car_customize_bay", "color": Color(0.98, 0.32, 0.82),
		"glyph": &"wrench", "title": "CAR PIMP", "label": "Car customs", "far": 40.0},
	{"id": SALVAGE_YARD, "group": &"salvage_yard", "color": Color(0.80, 0.52, 0.30),
		"glyph": &"gear", "title": "SALVAGE YARD", "label": "Scrap buyer", "far": 40.0},
	# Waterline Auto Body (scenes/world/chop_shop): its MapPin at the yard gate.
	{"id": &"chop_shop", "group": &"chop_shop", "color": Color(0.88, 0.30, 0.36),
		"glyph": &"car", "title": "WATERLINE AUTO BODY", "label": "Chop shop", "far": 40.0},
	{"id": &"atm", "group": &"atm", "color": Color(0.28, 0.52, 0.98), "icon": ATM_ICON, "title": "BRANK",
		"label": "ATM"},
]

static var _extra: Array[Dictionary] = []
static var _textures: Dictionary = {}


static func register(source: Dictionary) -> void:
	_extra.append(source)


static func all_sources() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	out.append_array(SOURCES)
	out.append_array(_extra)
	return out


## The row for an NPC archetype: its own, or the shop row for any other
## `*_vendor`. Empty for everyone else.
static func source_for_archetype(archetype: StringName) -> Dictionary:
	for src: Dictionary in all_sources():
		if StringName(src.get("archetype", &"")) == archetype:
			return src
	if String(archetype).ends_with("_vendor"):
		return {"id": archetype, "group": Npc.GROUP, "archetype": archetype, "color": SHOP_COLOR,
			"glyph": &"shop", "label": "Shop"}
	return {}


## Radians from world north. 0 = -Z, +π/2 = +X (east).
static func bearing_to(from: Vector3, to: Vector3) -> float:
	var delta := to - from
	return atan2(delta.x, -delta.z)


## Radians from world north for a look basis (camera -Z).
static func facing_yaw(basis: Basis) -> float:
	var fwd := -basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return 0.0
	fwd = fwd.normalized()
	return atan2(fwd.x, -fwd.z)


static func fade_alpha(distance: float, near_m: float, far_m: float) -> float:
	if distance >= far_m:
		return 0.0
	if distance <= near_m:
		return 1.0
	return 1.0 - inverse_lerp(near_m, far_m, distance)


# --------------------------------------------------------------------------
# Marks
# --------------------------------------------------------------------------

## Every place the map and compass know about, as marks:
## {id, kind, color, glyph, icon (Texture2D), shop, tag, world, node, title, body}.
## A Turf shop's keeper carries its `shop` id and its [method shop_tag]
## (every Turf business on the map gets one, also when its keeper's archetype
## has no row: [constant SHOP_COLOR] and the shop glyph).
## Quest pins are not in here (see [method collect]).
## With [param from] set, only places within [param reach] of it (the compass
## asks ten times a second; building a mark for every NPC and ATM on the map
## was most of its cost).
static func places(tree: SceneTree, from: Vector3 = Vector3.INF, reach: float = INF) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if tree == null:
		return out
	for node: Node in tree.get_nodes_in_group(Npc.GROUP):
		var npc := node as Npc
		if npc == null or not is_instance_valid(npc) or npc.has_meta(&"build_ghost"):
			continue
		if _beyond(npc.global_position, from, reach):
			continue
		var src := source_for_archetype(npc.archetype)
		var shop := Turf.shop_for_vendor(npc) if Turf != null else &""
		if src.is_empty() and shop != &"":
			src = {"id": npc.archetype, "group": Npc.GROUP, "color": SHOP_COLOR, "glyph": &"shop", "label": "Shop"}
		if npc.archetype == Npc.SCRAPPER:
			# A yard scene pins itself (group row below). A scrapper posted
			# without one (Brookhatten's salvage garage) carries the yard's pin.
			var yard := _source(SALVAGE_YARD)
			if not yard.is_empty() and not _under_group(npc, StringName(yard.get("group", &""))):
				out.append(_mark(yard, npc))
			continue
		if src.is_empty() or StringName(src.get("group", Npc.GROUP)) != Npc.GROUP:
			continue
		var mark := _mark(src, npc)
		# A row's "shop" names a shop that is not a Turf business (Curb Kings).
		mark["title"] = String(src.get("shop", npc.display_name))
		if shop != &"":
			mark["title"] = Turf.shop_name(shop)
			mark["shop"] = shop
			mark["tag"] = shop_tag(shop)
		out.append(mark)
	for src: Dictionary in all_sources():
		var group := StringName(src.get("group", &""))
		if group == &"" or group == Npc.GROUP:
			continue
		for node: Node in tree.get_nodes_in_group(group):
			var body := node as Node3D
			if body == null or not is_instance_valid(body) or body.has_meta(&"build_ghost") \
					or _beyond(body.global_position, from, reach):
				continue
			out.append(_mark(src, body))
	for node: Node in tree.get_nodes_in_group(ContactCatalog.GROUP):
		var contact := node as Node3D
		if contact == null or _beyond(contact.global_position, from, reach):
			continue
		var id := StringName(contact.get(&"contact"))
		if id == &"" or (contact.has_method(&"is_dead") and bool(contact.call(&"is_dead"))):
			continue
		var faction := ContactCatalog.gang_of(id)
		out.append({
			"id": id, "kind": &"contact", "color": GangCatalog.color(faction), "glyph": &"contact",
			"icon": contact_face(id), "world": contact.global_position, "node": contact,
			"title": ContactCatalog.display_name(id),
			"body": "%s  ·  %s" % [ContactCatalog.role(id), GangCatalog.short_name(faction)],
		})
	if GameState != null and RealEstate != null:
		for id: StringName in owned_property_ids():
			var at := RealEstate.entrance_position(id)
			if at == Vector3.ZERO or _beyond(at, from, reach):
				continue
			out.append(property_mark(id, at))
	out.append_array(owned_car_marks(tree, from, reach))
	return out


## The household's bought cars ([member Vehicle.net_owned]) as marks: ownership
## is the crew's (any of them drives or pimps any of them), so every crew member
## gets a pin on every one; the ones the local player paid for ([method
## Vehicle.bought_by_local], by account, so a rejoin keeps them) in
## [constant CAR_COLOR], a crewmate's dimmed ([constant CREW_CAR_COLOR]).
## Wrecks and the car the local player rides in have none. `node` is the car:
## the map moves its pin a few times a second ([method MapWindow.refresh_car_pins]).
static func owned_car_marks(tree: SceneTree, from: Vector3 = Vector3.INF, reach: float = INF) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if tree == null:
		return out
	var me := UIManager.local_player as Player if UIManager != null else null
	var riding: Node = me.occupied_vehicle() if me != null and me.is_in_vehicle() else null
	for node: Node in tree.get_nodes_in_group(Vehicle.GROUP):
		var car := node as Vehicle
		if car == null or not shows_car_pin(car) or car == riding or _beyond(car.global_position, from, reach):
			continue
		out.append(car_mark(car))
	return out


## [param car] gets a pin: owned, in the world here and not a wreck.
static func shows_car_pin(car: Vehicle) -> bool:
	return car != null and is_instance_valid(car) and car.is_inside_tree() and car.is_owned() \
		and not car.is_wrecked() and not car.is_queued_for_deletion() and not car.has_meta(&"net_parked")


## [param car]'s pin: the dealer's car glyph (a van's truck), its catalog name,
## and "Your car" or "Crew car · <buyer>".
static func car_mark(car: Vehicle) -> Dictionary:
	var mine := car.bought_by_local()
	var title := car.display_name
	var glyph := &"car"
	for row: Dictionary in CarDealerCatalog.ROWS:
		if String(row["scene"]) == car.scene_file_path:
			title = String(row["name"])
			if StringName(row.get("glyph", &"")) == &"truck":
				glyph = &"truck"
			break
	var body := Loc.text("Your car")
	if not mine:
		body = Loc.text("Crew car")
		if not car.net_buyer_name.strip_edges().is_empty():
			body = "%s  ·  %s" % [body, car.net_buyer_name.strip_edges()]
	return {
		"id": StringName(car.name), "kind": OWNED_CAR, "color": CAR_COLOR if mine else CREW_CAR_COLOR,
		"glyph": glyph, "icon": null, "world": car.global_position, "node": car,
		"title": Loc.text(title), "body": body, "mine": mine, "near": POI_NEAR, "far": CAR_FAR,
	}


## The household's properties that get a pin, in catalog order: every owned
## flat, whole building and garage on this map (the crib too), not Kastel HQ
## (its contacts and ATM mark it) and not a flat of a building the crew owns
## whole (the building's pin stands for it). Ownership is the household's
## ([member GameState.owned_properties], host-run, synced and saved), so every
## crew member sees the same pins, a late joiner too.
static func owned_property_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	if GameState == null or RealEstate == null:
		return out
	var whole: Dictionary = {}
	var rows := RealEstate.listings()
	for row: Dictionary in rows:
		if StringName(row.get("kind", &"")) == &"building" \
				and GameState.owns_property(StringName(row.get("id", &""))):
			whole[String(row.get("building", ""))] = true
	for row: Dictionary in rows:
		var id := StringName(row.get("id", &""))
		var kind := StringName(row.get("kind", &""))
		if not PROPERTY_GLYPHS.has(kind) or not GameState.owns_property(id):
			continue
		if kind == &"flat" and whole.has(String(row.get("building", ""))):
			continue
		out.append(id)
	return out


## Owned property [param id]'s mark at [param at]: its kind's glyph in the
## owner-plate green, the OWNED tag, its listing name, and "Flat · <buyer>".
static func property_mark(id: StringName, at: Vector3) -> Dictionary:
	var row := RealEstate.row(id)
	var kind := StringName(row.get("kind", &"flat"))
	var role := Loc.text(String(PROPERTY_ROLES.get(kind, PROPERTY_ROLES[&"flat"])), ROLE_CONTEXT)
	var who := GameState.property_owner(id)
	return {
		"id": id, "kind": PROPERTY, "property": kind, "color": FLAT_COLOR,
		"glyph": StringName(PROPERTY_GLYPHS.get(kind, &"house")), "icon": null, "tag": TAG_OWNED,
		"world": at, "node": null, "title": String(row.get("name", "")),
		"body": role if who.is_empty() else "%s  ·  %s" % [role, who],
	}


## How a place of [param kind] ([param id]: a contact or a property) is drawn,
## without its node: what a saved map mark ([PlaceMarks]) shows while its place
## is not in the world. The shop glyph for an unknown kind.
static func look_of(kind: StringName, id: StringName) -> Dictionary:
	if kind == &"contact":
		return {"kind": kind, "id": id, "color": GangCatalog.color(ContactCatalog.gang_of(id)),
			"glyph": &"contact", "icon": contact_face(id)}
	if kind == PROPERTY:
		var listing := StringName(RealEstate.row(id).get("kind", &"flat")) if RealEstate != null else &"flat"
		return {"kind": kind, "id": id, "color": FLAT_COLOR,
			"glyph": StringName(PROPERTY_GLYPHS.get(listing, &"house")), "icon": null}
	var src := _source(kind)
	if src.is_empty():
		src = source_for_archetype(kind)
	if src.is_empty():
		return {"kind": kind, "id": id, "color": SHOP_COLOR, "glyph": &"shop", "icon": null}
	return {"kind": kind, "id": id, "color": src.get("color", Color.WHITE),
		"glyph": StringName(src.get("glyph", &"")), "icon": texture(String(src.get("icon", "")))}


## A place kind's icon alone (no node): what [method paint_poi] needs to draw
## the same icon off the map (a tip card). Empty for an unknown [param id].
static func icon_mark(id: StringName) -> Dictionary:
	var src := _source(id)
	if src.is_empty():
		return {}
	return {"id": id, "kind": id, "color": src.get("color", Color.WHITE),
		"glyph": StringName(src.get("glyph", &"")), "icon": texture(String(src.get("icon", "")))}


## What the crew holds Turf shop [param id] by: [constant TAG_OWNED] once
## bought, [constant TAG_EXTORTED] while it pays the Kastel protection, else
## &"". Turf state is the household's (one crew, host-run, synced to every
## peer), so whoever did it, everyone sees the same tag.
static func shop_tag(id: StringName) -> StringName:
	if id == &"" or Turf == null:
		return &""
	if Turf.shop_bought(id):
		return TAG_OWNED
	if Turf.shop_owner(id) == TurfCatalog.KASTEL:
		return TAG_EXTORTED
	return &""


## The tag's word and colour ([UITheme] GOOD / WARN), or [] for none.
static func tag_style(tag: StringName) -> Array:
	match tag:
		TAG_OWNED:
			return ["OWNED", UITheme.GOOD]
		TAG_EXTORTED:
			return ["EXTORTED", UITheme.WARN]
	return []


static func _source(id: StringName) -> Dictionary:
	for src: Dictionary in all_sources():
		if StringName(src.get("id", &"")) == id:
			return src
	return {}


static func _under_group(node: Node, group: StringName) -> bool:
	var at := node
	while at != null:
		if group != &"" and at.is_in_group(group):
			return true
		at = at.get_parent()
	return false


static func _mark(src: Dictionary, node: Node3D) -> Dictionary:
	return {
		"id": src.get("id", &""), "kind": src.get("id", &""), "color": src.get("color", Color.WHITE),
		"glyph": StringName(src.get("glyph", &"")), "icon": texture(String(src.get("icon", ""))),
		"world": node.global_position, "node": node,
		"title": String(src.get("title", src.get("label", ""))), "body": String(src.get("label", "")),
		"near": float(src.get("near", POI_NEAR)), "far": float(src.get("far", POI_FAR)),
	}


## A contact's head picture: their catalog icon, else the bust baked from
## their model ([ContactPortrait], shared with the map pins). Null until
## one is baked.
static func contact_face(id: StringName) -> Texture2D:
	var icon := ContactCatalog.icon_path(id)
	if not icon.is_empty():
		var tex := texture(icon)
		if tex != null:
			return tex
	return ContactPortrait.cached(ContactCatalog.model_path(id))


static func texture(path: String) -> Texture2D:
	if path.is_empty():
		return null
	if not _textures.has(path):
		_textures[path] = load(path) as Texture2D if ResourceLoader.exists(path) else null
	return _textures[path] as Texture2D


## Compass marks around [param from]: the nearest few places within
## [constant POI_FAR] (faded from [constant POI_NEAR]), plus every quest pin.
static func collect(tree: SceneTree, from: Vector3) -> Array[Dictionary]:
	var marks: Array[Dictionary] = []
	if tree == null:
		return marks
	var near: Array[Dictionary] = []
	var reach := CAR_FAR
	for src: Dictionary in all_sources():
		reach = maxf(reach, float(src.get("far", POI_FAR)))
	for mark: Dictionary in places(tree, from, reach):
		# A marked place shows once, as its marked pin (below).
		if PlaceMarks.covers(mark):
			continue
		var dist := from.distance_to(mark["world"] as Vector3)
		# Standing at your car: its bearing swings round and tells nothing.
		if StringName(mark.get("kind", &"")) == OWNED_CAR \
				and MapWindow.flat_distance(from, mark["world"] as Vector3) < CAR_NEAR_HIDE:
			continue
		var alpha := fade_alpha(dist, float(mark.get("near", POI_NEAR)), float(mark.get("far", POI_FAR)))
		if alpha <= 0.01:
			continue
		mark["alpha"] = alpha
		mark["dist"] = dist
		mark["shape"] = SHAPE_ICON
		near.append(mark)
	near.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["dist"]) < float(b["dist"]))
	marks.append_array(near.slice(0, COMPASS_MAX))
	if QuestLog != null:
		for wp: Dictionary in QuestLog.active_waypoints():
			marks.append({
				"id": wp.get("id", &"quest"),
				"color": wp.get("color", Color(0.96, 0.82, 0.18)),
				"shape": SHAPE_DIAMOND,
				"world": wp.get("world", Vector3.ZERO),
				"alpha": 1.0,
				"label": wp.get("label", ""),
				"node": null,
			})
	var markers: Array[Dictionary] = []
	var own := MapWindow.marker_waypoint()
	if not own.is_empty():
		markers.append(own)
	markers.append_array(MapWindow.peer_marker_waypoints())
	for marker: Dictionary in markers:
		marks.append({
			"id": marker["id"],
			"color": marker["color"],
			"shape": SHAPE_DIAMOND,
			"outline": true,
			"world": marker["world"],
			"alpha": 1.0,
			"label": "",
			"node": null,
		})
	# Places the player marked on the map: at any range, their own icon in
	# the marker halo.
	for row: Dictionary in PlaceMarks.rows():
		var mark := (row["look"] as Dictionary).duplicate()
		mark["world"] = row["world"]
		mark["shape"] = SHAPE_ICON
		mark["alpha"] = 1.0
		mark["node"] = null
		mark["key"] = row["key"]
		marks.append(mark)
	return marks


# --------------------------------------------------------------------------
# Drawing
# --------------------------------------------------------------------------

## One place icon centred on [param at], [param r] px in radius: a dark disc
## with a ring in the place's colour and its picture, texture or glyph
## inside. The player kind is a bare arrow turned by [param heading]
## (radians, 0 = up the screen). A shop's tag is the map's to place
## ([method paint_tag], under its pin's brackets); the compass strip has no
## room for one. A place the player marked ([PlaceMarks], `marked`) wears a
## halo in their marker colour and the marker's small diamond at its top right.
static func paint_poi(ci: CanvasItem, mark: Dictionary, at: Vector2, r: float, alpha: float = 1.0,
		heading: float = 0.0) -> void:
	var color: Color = mark.get("color", Color.WHITE)
	var kind := StringName(mark.get("kind", &""))
	if kind == &"player":
		paint_arrow(ci, at, r, heading, Color(color, color.a * alpha))
		return
	var marked := bool(mark.get("marked", false))
	var halo := MapWindow.own_marker_color()
	if marked:
		ci.draw_circle(at, r + MARK_HALO + 1.6, Color(DISC_RIM, DISC_RIM.a * alpha))
		ci.draw_circle(at, r + MARK_HALO, Color(halo, alpha))
	ci.draw_circle(at, r + 1.6, Color(DISC_RIM, DISC_RIM.a * alpha))
	ci.draw_circle(at, r, Color(DISC, DISC.a * alpha))
	var ring := Color(color, 0.85 * alpha)
	var ring_w := maxf(1.5, r * 0.14)
	var icon := mark.get("icon", null) as Texture2D
	if icon != null and kind == &"contact":
		# A head picture fills the disc, cut round under the ring: its
		# shoulders reach past an inscribed square.
		_paint_face(ci, icon, at, r, alpha)
		ci.draw_arc(at, r - 0.8, 0.0, TAU, 32, ring, ring_w, true)
	else:
		ci.draw_arc(at, r - 0.8, 0.0, TAU, 32, ring, ring_w, true)
		if icon != null:
			var tex := icon.get_size()
			var fit := r * 1.45 / maxf(1.0, maxf(tex.x, tex.y))
			var box := Rect2(at - tex * fit * 0.5, tex * fit)
			ci.draw_texture_rect(icon, box, false, Color(1, 1, 1, alpha))
		else:
			var glyph := StringName(mark.get("glyph", &"shop"))
			HubTile.paint_glyph(ci, glyph, at, r * 0.56, Color(color, alpha), Color(DISC, alpha))
	if marked:
		MapWindow.paint_marker(ci, at + Vector2(r, -r) * 0.78, maxf(2.6, r * 0.34), halo, alpha)


## [param face] scaled to [constant FACE_SCALE] of [param r] across and cut to
## the disc: a polygon circle with the picture's UVs.
static func _paint_face(ci: CanvasItem, face: Texture2D, at: Vector2, r: float, alpha: float) -> void:
	var tex := face.get_size()
	var fit := r * FACE_SCALE / maxf(1.0, maxf(tex.x, tex.y))
	var box := Rect2(at - tex * fit * 0.5, tex * fit)
	var points := PackedVector2Array()
	var uvs := PackedVector2Array()
	for i in FACE_SIDES:
		var p := at + Vector2.from_angle(TAU * float(i) / float(FACE_SIDES)) * (r - 0.5)
		points.append(p)
		uvs.append((p - box.position) / box.size)
	ci.draw_polygon(points, PackedColorArray([Color(1, 1, 1, alpha)]), uvs, face)


## A shop's small tag ([method tag_style]: green OWNED, yellow EXTORTED)
## centred under an icon, its top at [param top]. Nothing for no tag.
static func paint_tag(ci: CanvasItem, tag: StringName, top: Vector2, r: float, alpha: float) -> void:
	var style := tag_style(tag)
	var font := UITheme.font_title()
	if style.is_empty() or font == null:
		return
	var fs := _tag_font_size(r)
	var text := Loc.text(String(style[0]))
	var sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pos := Vector2(top.x - sz.x * 0.5, top.y + font.get_ascent(fs))
	ci.draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 3, Color(0, 0, 0, alpha))
	ci.draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(style[1] as Color, alpha))


## Width in px of [param tag] under an icon of radius [param r] (0 for none):
## the map fans tagged pins far enough apart that a tag clears its neighbours.
static func tag_width(tag: StringName, r: float) -> float:
	var style := tag_style(tag)
	var font := UITheme.font_title()
	if style.is_empty() or font == null:
		return 0.0
	return font.get_string_size(Loc.text(String(style[0])), HORIZONTAL_ALIGNMENT_LEFT, -1, _tag_font_size(r)).x


static func _tag_font_size(r: float) -> int:
	return clampi(int(r * 0.72), 8, 12)


## The player arrow ([code]player[/code] glyph) turned to [param heading],
## with a dark rim.
static func paint_arrow(ci: CanvasItem, at: Vector2, r: float, heading: float, color: Color) -> void:
	ci.draw_set_transform(at, heading, Vector2.ONE)
	HubTile.paint_glyph(ci, &"player", Vector2.ZERO, r * 1.18, Color(DISC_RIM, color.a), color)
	HubTile.paint_glyph(ci, &"player", Vector2.ZERO, r * 0.94, color, color)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


static func _beyond(at: Vector3, from: Vector3, reach: float) -> bool:
	return from.is_finite() and from.distance_squared_to(at) > reach * reach
