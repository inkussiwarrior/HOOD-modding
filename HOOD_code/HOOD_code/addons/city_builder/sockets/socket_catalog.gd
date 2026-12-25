@tool
class_name SocketCatalog
extends RefCounted

## Every world socket the gameplay looks up, as the City Builder's Quest
## Sockets tab places them (editor only). One row per node: its exact name,
## the parent it goes under in a new map, where it lived in the old default
## world (removed; the source of the scripts and properties below), how code
## finds it, a category with a colour and an icon, and one plain line on what
## the game does there.
##
## Row fields:
## - `key`: unique, the new-map path (`parent/name`).
## - `name`, `parent`: node name and parent path from the world root in a new map.
## - `default_path`: the node's path in the default world.
## - `kind`: how code finds it ([constant KIND_SOCKET] ...); `id`: the value it
##   matches on (socket_id, slot, contact_id, zone_id or the vendor's node name).
## - `script` or `scene`: what the node is; `props`: properties to set.
##   `default_scene`: the default world's scene when it differs (the crib).
## - `category` (its colour), `desc`, `shape` (gizmo outline), `icon` (editor
##   icon name, from the shape), `front` (+1 when the facing arrow points +Z,
##   -1 for -Z).
## - `max`: how many of this id may exist (0 = no limit). More is a duplicate.
## - `placeable`: false when the node comes inside a scene (`with_scene`).
## - `new_map_only`: not in the default world (it has a code fallback there).
## - `optional`: not needed for the questline (graffiti).
## - `business`: the [constant TurfCatalog.BUSINESSES] shop the row belongs to
##   (shopkeepers, fitting spots); a world whose TurfDistricts lists its shops
##   without it does not need the row ([method shop_on_map]).
##
## Sources: the default world's nodes, the CityV2 inventory (branch CityV2,
## docs/cityv2/INVENTORY.md section 2) and its world shell (the taxi stops).
## Check: tools/city_builder_sockets_check.gd; smoke `socket_catalog`.

const QUEST_SOCKET := "res://scripts/world/quest_socket.gd"
const SPAWN_SOCKET := "res://scripts/world/player_spawn_socket.gd"
const CONTACT_POST := "res://scripts/world/contact_post.gd"
const GANG_ZONE := "res://scripts/world/gang_zone.gd"
const GRAFFITI_SPOT := "res://scripts/world/city/graffiti_spot.gd"
const NPC_SCENE := "res://scenes/npc/npc.tscn"
const GANG_ZONE_SCENE := "res://scenes/world/gang_zone.tscn"

const KIND_SOCKET := &"socket"
const KIND_SPAWN := &"spawn"
const KIND_POST := &"post"
const KIND_ZONE := &"zone"
const KIND_VENDOR := &"vendor"
const KIND_GRAFFITI := &"graffiti"
## A story building the code finds by node name (any `Buildings` folder, or
## any BuildingInterior with that name).
const KIND_BUILDING := &"building"
const BUILDING_NAMES: Array[StringName] = [&"PlayersGarage", &"KastelHQ"]
## The same buildings by scene, whatever the node is called (the City Builder
## names a placed scene after its file: `players_garage`, `kastel_hq`).
const BUILDING_SCENES := {
	"res://scenes/world/garages/players_garage.tscn": &"PlayersGarage",
	"res://scenes/world/buildings/kastel_hq.tscn": &"KastelHQ",
}

## Owner cap on community graffiti spots in a whole map.
const GRAFFITI_MAX := 11
const GRAFFITI_PARENT := "Graffiti"

const SHAPE_PERSON := &"person"
const SHAPE_CAR := &"car"
const SHAPE_VAN := &"van"
const SHAPE_SPOT := &"spot"
const SHAPE_WALL := &"wall"
const SHAPE_TABLE := &"table"
const SHAPE_CRATE := &"crate"
const SHAPE_ZONE := &"zone"
## Editor theme icon per shape (each row's `icon`).
const SHAPE_ICONS := {
	SHAPE_PERSON: "CharacterBody3D", SHAPE_CAR: "VehicleBody3D", SHAPE_VAN: "VehicleBody3D",
	SHAPE_SPOT: "Marker3D", SHAPE_WALL: "Sprite3D", SHAPE_TABLE: "MeshInstance3D", SHAPE_CRATE: "BoxMesh",
	SHAPE_ZONE: "Area3D",
}

## Tab order. `icon` is an editor theme icon name.
const CATEGORIES: Array[Dictionary] = [
	{"id": &"buildings", "title": "Key Buildings", "color": Color(1.0, 0.65, 0.35), "icon": "PackedScene",
		"blurb": "The two story buildings the code finds by name: the Crib and Kastel HQ."},
	{"id": &"spawns", "title": "Spawns", "color": Color(0.35, 0.85, 0.45), "icon": "CharacterBody3D",
		"blurb": "Where players appear: new game, after a death, after a heist."},
	{"id": &"story", "title": "Story", "color": Color(0.98, 0.8, 0.2), "icon": "Favorites",
		"blurb": "Story steps that need a fixed spot."},
	{"id": &"heists", "title": "Heists & HQ", "color": Color(0.95, 0.3, 0.25), "icon": "Key",
		"blurb": "Kastel HQ yard and planner order drops."},
	{"id": &"jobs", "title": "Jobs", "color": Color(0.3, 0.6, 1.0), "icon": "Marker3D",
		"blurb": "Phone jobs: givers, vans, pick-ups and drop-offs."},
	{"id": &"deals", "title": "Weed Deals", "color": Color(0.7, 0.45, 1.0), "icon": "Groups",
		"blurb": "Where weed buyers wait."},
	{"id": &"missions", "title": "Missions", "color": Color(1.0, 0.55, 0.15), "icon": "VehicleBody3D",
		"blurb": "Territory missions against the Harbour Boys (planner)."},
	{"id": &"taxi", "title": "Taxi", "color": Color(0.2, 0.9, 0.9), "icon": "Camera3D",
		"blurb": "Taxi drop-off stops."},
	{"id": &"services", "title": "Sewers & Services", "color": Color(0.8, 0.65, 0.45), "icon": "Area3D",
		"blurb": "Sewer stairs, the dump, the salvage yard, fitting rooms."},
	{"id": &"contacts", "title": "Kastel Contacts", "color": Color(0.95, 0.35, 0.75), "icon": "Skeleton3D",
		"blurb": "Where each Kastel family member stands, and the car-delivery yard."},
	{"id": &"shops", "title": "Shopkeepers", "color": Color(0.4, 0.85, 0.75), "icon": "Environment",
		"blurb": "The vendor behind each shop counter."},
	{"id": &"graffiti", "title": "Graffiti", "color": Color(0.88, 0.88, 0.88), "icon": "Sprite3D",
		"blurb": "Community graffiti wall spots (at most 11 in a map)."},
]

static var _rows: Array[Dictionary] = []
static var _by_key: Dictionary = {}


static func category(id: StringName) -> Dictionary:
	for cat: Dictionary in CATEGORIES:
		if cat["id"] == id:
			return cat
	return {}


static func color_of(id: StringName) -> Color:
	return category(id).get("color", Color(0.7, 0.7, 0.7))


static func rows() -> Array[Dictionary]:
	if _rows.is_empty():
		_build()
	return _rows


static func row(key: String) -> Dictionary:
	if _rows.is_empty():
		_build()
	return _by_key.get(key, {})


static func rows_in(category_id: StringName) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r: Dictionary in rows():
		if r["category"] == category_id:
			out.append(r)
	return out


## The graffiti pool row (one row for every spot, up to [constant GRAFFITI_MAX]).
static func graffiti_row() -> Dictionary:
	return row(GRAFFITI_PARENT + "/GraffitiSpot")


## What [param node] is to the catalog: `{kind, id}`, or {} for any other node.
## Cheap (script path and parent name), safe for gizmo `_has_gizmo`.
static func classify(node: Node) -> Dictionary:
	if node == null:
		return {}
	var script := node.get_script() as Script
	var path := script.resource_path if script != null else ""
	match path:
		QUEST_SOCKET:
			return {"kind": KIND_SOCKET, "id": StringName(node.get(&"socket_id"))}
		SPAWN_SOCKET:
			return {"kind": KIND_SPAWN, "id": StringName(str(node.get(&"slot")))}
		CONTACT_POST:
			return {"kind": KIND_POST, "id": StringName(node.get(&"contact_id"))}
		GANG_ZONE:
			return {"kind": KIND_ZONE, "id": StringName(node.get(&"zone_id"))}
		GRAFFITI_SPOT:
			return {"kind": KIND_GRAFFITI, "id": &""}
	var parent := node.get_parent()
	if node is Node3D and node.name in BUILDING_NAMES and not node.scene_file_path.is_empty():
		return {"kind": KIND_BUILDING, "id": StringName(node.name)}
	if node is Node3D and BUILDING_SCENES.has(node.scene_file_path):
		return {"kind": KIND_BUILDING, "id": BUILDING_SCENES[node.scene_file_path]}
	if node is Node3D and parent != null and parent.name == &"Vendors":
		return {"kind": KIND_VENDOR, "id": StringName(node.name)}
	return {}


## The first row that matches [param kind] / [param id] (several rows can).
static func row_for(kind: StringName, id: StringName) -> Dictionary:
	for r: Dictionary in rows():
		if r["kind"] == kind and (r["id"] == id or kind == KIND_GRAFFITI):
			return r
	return {}


static func pool_key(kind: StringName, id: StringName) -> String:
	return "%s:%s" % [kind, id]


## [param r]'s shop is on the world under [param root], so the row is needed
## there. A row tied to a [constant TurfCatalog.BUSINESSES] shop (`business`:
## each shopkeeper and fitting spot) needs that shop in the world's
## [TurfDistricts] business list, the shops the map has a counter for; an
## empty list or no TurfDistricts keeps every shop (the default map). Rows
## with no shop are always needed.
static func shop_on_map(r: Dictionary, root: Node) -> bool:
	var business := StringName(r.get("business", &""))
	if business == &"" or root == null:
		return true
	# Shops on every map (the laundromat) need no TurfDistricts listing.
	if bool(TurfCatalog.business(business).get("every_map", false)):
		return true
	var grid: Node = root.get_node_or_null(^"TurfDistricts")
	var listed: Variant = grid.get(&"businesses") if grid != null else null
	if not (listed is Array) or (listed as Array).is_empty():
		return true
	return (listed as Array).any(func(b: Variant) -> bool:
		return b is Dictionary and StringName((b as Dictionary).get("id", &"")) == business)


## Matches the rows to the nodes under [param root] (a world scene, in the
## editor or freshly instantiated). Returns:
## - `nodes`: row key -> Node (rows with no node are missing);
## - `pools`: pool key -> Array of every node found with that kind / id;
## - `extra`: nodes the catalog has no row for (an unknown socket_id, ...);
## - `graffiti`: every GraffitiSpot.
## A row takes the node at its own path first (new map or default world), then
## the next unclaimed node of its kind and id, so a socket inside a placed
## scene or under another folder still counts.
static func scan(root: Node) -> Dictionary:
	var pools: Dictionary = {}
	var order: Array[Node] = []
	if root != null:
		_collect(root, pools, order)
	var nodes: Dictionary = {}
	var taken: Dictionary = {}
	var graffiti: Array = pools.get(pool_key(KIND_GRAFFITI, &""), [])
	for r: Dictionary in rows():
		if r["kind"] == KIND_GRAFFITI:
			continue
		var pool: Array = pools.get(pool_key(r["kind"], r["id"]), [])
		for path: String in [r["key"], r["default_path"]]:
			if path.is_empty():
				continue
			var at: Node = root.get_node_or_null(NodePath(path)) if root != null else null
			if at != null and pool.has(at) and not taken.has(at):
				nodes[r["key"]] = at
				taken[at] = true
				break
	for r: Dictionary in rows():
		if r["kind"] == KIND_GRAFFITI or nodes.has(r["key"]):
			continue
		for node: Node in pools.get(pool_key(r["kind"], r["id"]), []):
			if not taken.has(node):
				nodes[r["key"]] = node
				taken[node] = true
				break
	var extra: Array = []
	for node: Node in order:
		var info := classify(node)
		if info["kind"] != KIND_GRAFFITI and not taken.has(node) and row_for(info["kind"], info["id"]).is_empty():
			extra.append(node)
	return {"nodes": nodes, "pools": pools, "extra": extra, "graffiti": graffiti}


static func _collect(node: Node, pools: Dictionary, order: Array[Node]) -> void:
	var info := classify(node)
	if not info.is_empty():
		var key := pool_key(info["kind"], info["id"])
		if not pools.has(key):
			pools[key] = []
		(pools[key] as Array).append(node)
		order.append(node)
	for child: Node in node.get_children():
		_collect(child, pools, order)


# --- Data ------------------------------------------------------------------

static func _build() -> void:
	_rows.clear()
	_by_key.clear()
	# Key buildings.
	_add({"name": "PlayersGarage", "parent": "City/Buildings", "default_path": "Neighborhood/QuayWorks/Buildings/PlayersGarage",
		"kind": KIND_BUILDING, "id": &"PlayersGarage", "scene": "res://scenes/world/garages/players_garage.tscn",
		"default_scene": "res://scenes/world/garages/garage_compact_mini.tscn", "category": &"buildings",
		"shape": SHAPE_ZONE, "max": 1, "front": 1,
		"desc": "The Crib: the story opens here, every death respawns here, the lockpick drawer. Roller door on a quiet street; GarageSpawn1..4 inside."})
	_add({"name": "KastelHQ", "parent": "City/Buildings", "default_path": "Neighborhood/Buildings/KastelHQ",
		"kind": KIND_BUILDING, "id": &"KastelHQ", "scene": "res://scenes/world/buildings/kastel_hq.tscn",
		"category": &"buildings", "shape": SHAPE_ZONE, "max": 1, "front": 1,
		"desc": "Kastel HQ: the heist computer, ready shelf, printer table, Zakaria's bench, safe. Next to a drivable yard (KastelDropoff, contact posts); KastelSpawn1..4 inside."})
	# Spawns.
	var spawn_desc := "Clean-save spawn for crew slot %d (1 = host); the default spawn when nothing else applies. Facing = -Z."
	for slot: int in range(1, 5):
		var props := {"slot": slot} if slot > 1 else {}
		_add({"name": "Spawn%d" % slot, "parent": "SpawnPoints", "kind": KIND_SPAWN, "id": StringName(str(slot)),
			"script": SPAWN_SOCKET, "props": props, "category": &"spawns", "shape": SHAPE_PERSON, "max": 1,
			"desc": spawn_desc % slot})
	var garage_labels := ["Story opening: wake up in the PlayersGarage (P1)", "Story opening: P2",
		"Story opening: P3", "Story opening: P4"]
	for i: int in 4:
		_socket("GarageSpawn%d" % (i + 1), "QuestSockets", &"garage_spawn", garage_labels[i], &"spawns", SHAPE_PERSON,
			"Inside the Crib (PlayersGarage): a new crew wakes up here, and every death respawns here. Facing = -Z.")
	_socket("IntroSpawn", "QuestSockets", &"intro_spawn", "New game: the host's first spawn", &"spawns", SHAPE_PERSON,
		"On the sidewalk at the kerb: a clean save starts here, where the opening's taxi drops the host off (first-time co-op joiners appear beside the host). Facing = -Z.", 1)
	_socket("IntroTaxiFrom", "QuestSockets", &"intro_taxi_from", "Opening: the taxi comes from here", &"spawns", SHAPE_CAR,
		"On the road, off camera: the opening's taxi starts here and drives to the kerb beside IntroSpawn. The camera marks are QuestSockets/IntroCamera/A, B, C.", 1)
	_socket("IntroTaxiTo", "QuestSockets", &"intro_taxi_to", "Opening: the taxi drives off to here", &"spawns", SHAPE_CAR,
		"On the road, past the camera's view: the opening's taxi leaves the kerb toward here and is gone once off screen.", 1)
	for i: int in 4:
		_socket("KastelSpawn%d" % (i + 1), "QuestSockets", &"kastel_spawn", "Wake up at HQ after a heist", &"spawns",
			SHAPE_PERSON, "Inside Kastel HQ: the crew stands here after the HEIST COMPLETE summary. Facing = -Z.")
	# Story.
	_socket("StashFlat", "QuestSockets", &"stash_flat", "Story: Harbour stash flat", &"story", SHAPE_CRATE,
		"Spare story hook (Stolen Goods is retired): a resident flat for a break-in beat; Story.stash_flat resolves the flat around it.", 1)
	for side: String in ["NorthEast", "West", "South", "East", "NearBack"]:
		_socket("RaidSpawn" + side, "QuestSockets/RaidSpawns", &"raid_spawn", "Home Turf raid spawn " + side, &"story",
			SHAPE_PERSON, "A raid crew on the Crib (Home Turf, turf raids) spawns here: open street on the navmesh, a 30-75 m walk to the Crib's street door, out of its sight.")
	# Heists & HQ.
	_socket("KastelDropoff", "QuestSockets", &"kastel_dropoff", "Kastel Dropoff", &"heists", SHAPE_ZONE,
		"Kastel HQ yard, drivable: heist bags bank within 5.5 m, the crew counts as home within 18 m. Story van, planner and taxi focus.", 1)
	_socket("HeistLineup", "QuestSockets", &"heist_lineup", "Heist summary line-up (crew looks along -Z)", &"heists",
		SHAPE_PERSON, "HEIST COMPLETE: the middle of the crew line-up in the HQ parking; keep about 8 m clear on its -Z side (the camera).", 1)
	for i: int in 3:
		_socket("HeistOrderDrop%d" % (i + 1), "QuestSockets", &"heist_order_drop", "Order Drop %d" % (i + 1), &"heists",
			SHAPE_CRATE, "Planner orders land on one of these open street spots; also a fallback for job givers, vans and drops.")
	# Jobs.
	_socket("Apartment", "QuestSockets", &"apartment", "Apartment", &"jobs", SHAPE_SPOT,
		"Fallback drop-off for jobs when nothing better is found. Any downtown street spot.", 1)
	for i: int in 2:
		_socket("JobPickup%d" % (i + 1), "QuestSockets", &"job_pickup", "Job Depot %d" % (i + 1), &"jobs", SHAPE_CRATE,
			"Delivery jobs pick parcels up here. A street spot.")
	for i: int in 5:
		_socket("JobDropoff%d" % (i + 1), "QuestSockets", &"job_dropoff", "Job Drop %d" % (i + 1), &"jobs", SHAPE_CRATE,
			"Courier drop ring (a run picks 2-4); also a hit-job spot. Spread them out.")
	var giver_desc := "Where a job giver stands; the taker gets the nearest one. -Z faces the street. Keep one within about 100 m of every area."
	for i: int in 10:
		_socket("JobGiver%d" % (i + 1), "QuestSockets/JobSockets", &"job_giver", "Job Giver %d" % (i + 1), &"jobs",
			SHAPE_PERSON, giver_desc)
	for pair: Array in [["MidtownPlaza", "Midtown Plaza"], ["GrandAve", "Grand Ave"], ["FrontSt", "Front St"],
			["Narrows", "Narrows"], ["RiverWalk", "River Walk"], ["EastEnd", "East End"]]:
		_socket("JobGiver" + pair[0], "QuestSockets/JobSockets", &"job_giver", "Job Giver " + pair[1], &"jobs",
			SHAPE_PERSON, giver_desc)
	var van_desc := "Courier Run / Trash Collector: the job van parks here; boxes go on flat ground beside its +X side, off traffic lanes. Arrow = heading."
	for pair: Array in [["Garage1", "Garage 1"], ["Garage2", "Garage 2"], ["FrontSt", "Front St"], ["DowntownYard", "Downtown Yard"]]:
		_socket("JobVan" + pair[0], "QuestSockets/JobSockets", &"job_van", "Job Van " + pair[1], &"jobs", SHAPE_VAN, van_desc)
	for pair: Array in [["Garage1", "Garage 1"], ["Garage2", "Garage 2"], ["FrontSt", "Front St"], ["DowntownYard", "Downtown Yard"]]:
		_socket("JobVanGiver" + pair[0], "QuestSockets/JobSockets", &"job_van_giver", "Van Giver " + pair[1], &"jobs",
			SHAPE_PERSON, "The van job's giver: stands about 3 m beside its job van. One per JobVan.")
	for pair: Array in [["GrandAve", "Grand Ave"], ["EastEnd", "East End"], ["Narrows", "Narrows"], ["BankPlaza", "Bank Plaza"],
			["CanalEast", "Canal East"], ["UnionSt", "Union St"]]:
		_socket("JobDrop" + pair[0], "QuestSockets/JobSockets", &"job_dropoff", "Job Drop " + pair[1], &"jobs", SHAPE_CRATE,
			"Courier drop ring (a run picks 2-4); also a hit-job spot. Spread them out.")
	_socket("JobPickupMidtownYard", "QuestSockets/JobSockets", &"job_pickup", "Job Pickup Midtown Yard", &"jobs",
		SHAPE_CRATE, "Delivery jobs pick parcels up here. A street spot.")
	# Weed deals.
	for i: int in 6:
		_socket("WeedClient%d" % (i + 1), "QuestSockets", &"weed_client", "Client Meet %d" % (i + 1), &"deals",
			SHAPE_PERSON, "A weed buyer waits on one of these for a scheduled deal; hit targets loiter here too. Quiet corners, spread out.")
	# Missions.
	for i: int in 4:
		_socket("Spawn%d" % (i + 1), "QuestSockets/Missions/Wipeout", &"wipeout_spawn", "Wipe-out Harbour Boys", &"missions",
			SHAPE_PERSON, "Container Yard Sweep: two Harbour Boys stand on each. One open yard, spots within about 20 m.")
	for i: int in 3:
		_socket("Van%d" % (i + 1), "QuestSockets/Missions/Vans", &"vans_van", "Harbour Van %d" % (i + 1), &"missions",
			SHAPE_VAN, "Depot Lane Vans: a Harbour van to steal (cash, printers, guns in order). Bays about 8.5 m apart, drivable out. Front = +Z.")
	for i: int in 5:
		_socket("Guard%d" % (i + 1), "QuestSockets/Missions/Vans", &"vans_guard", "Van Guard", &"missions", SHAPE_PERSON,
			"Depot Lane Vans: a guard by the vans.")
	_socket("Start", "QuestSockets/Missions/Convoy", &"convoy_start", "Convoy Start (Canal St)", &"missions", SHAPE_VAN,
		"Stop the Delivery: the van starts on the traffic loop nearest here. Same closed, populated loop as Goal.", 1)
	_socket("Goal", "QuestSockets/Missions/Convoy", &"convoy_goal", "Convoy Goal (Works Rd at Depot Ln)", &"missions",
		SHAPE_ZONE, "Stop the Delivery: if the van gets here, the mission is lost. Well down the loop from Start.", 1)
	for i: int in 4:
		_socket("Car%d" % (i + 1), "QuestSockets/Missions/Bombs", &"bomb_car", "Rigged Car?", &"missions", SHAPE_CAR,
			"Rigged Cars: a sedan parks in this stall, some hold bombs. Front = +Z, trunk at -Z.")
	for i: int in 4:
		_socket("Spawn%d" % (i + 1), "QuestSockets/Missions/CanalLot", &"canal_wipeout_spawn", "Canal Lot Harbour Boys",
			&"missions", SHAPE_PERSON, "Canal Street Lot: two Harbour Boys stand on each. One lot.")
	for i: int in 6:
		_socket("Car%d" % (i + 1), "QuestSockets/Missions/GarageRoof", &"downtown_bomb_car", "Roof Car?", &"missions",
			SHAPE_CAR, "Garage Roof: a sedan on the parking-garage top deck, some hold bombs. Front = +Z.")
	for i: int in 3:
		_socket("Van%d" % (i + 1), "QuestSockets/Missions/NarrowsVans", &"narrows_vans_van", "Back Court Van %d" % (i + 1),
			&"missions", SHAPE_VAN, "Back Court Vans: a Harbour van in a poor-district back court (cash, cash, printers). Front = +Z.")
	for i: int in 7:
		_socket("Guard%d" % (i + 1), "QuestSockets/Missions/NarrowsVans", &"narrows_vans_guard", "Back Court Guard",
			&"missions", SHAPE_PERSON, "Back Court Vans: a guard in the court.")
	for i: int in 6:
		_socket("Spawn%d" % (i + 1), "QuestSockets/Missions/NarrowsPurge", &"narrows_wipeout_spawn",
			"Narrows Purge Harbour Boys", &"missions", SHAPE_PERSON, "Narrows Purge: two Harbour Boys per spot along a run of alleys.")
	for spec: Array in [["StartA", &"midtown_convoy_start_a", "Van A Start (Canal St East)", SHAPE_VAN],
			["GoalA", &"midtown_convoy_goal_a", "Van A Stop (Front St)", SHAPE_ZONE],
			["StartB", &"midtown_convoy_start_b", "Van B Start (Front St)", SHAPE_VAN],
			["GoalB", &"midtown_convoy_goal_b", "Van B Stop (Canal St East)", SHAPE_ZONE]]:
		_socket(spec[0], "QuestSockets/Missions/TwoVanRun", spec[1], spec[2], &"missions", spec[3],
			"Two-Van Run: each van's start and stop sit on its own closed, populated loop; the two loops circle one block opposite ways.", 1)
	# Taxi: every taxi_<id> socket is one phone TAXI stop (Brookhatten's
	# list; a world without any falls back to Taxi.STOPS). The label after
	# "Taxi stop: " is the name on the phone; node meta taxi_area overrides
	# the turf district shown under it.
	for spec: Array in [["TaxiKastel", &"taxi_kastel", "Taxi stop: Kastel HQ", "in the Kastel HQ yard"],
			["TaxiHardware", &"taxi_hardware", "Taxi stop: Square Hardware", "in front of the hardware store"],
			["TaxiGrocery", &"taxi_grocery", "Taxi stop: Save-Rite & Scrap Yard", "between the grocery and the scrap yard"],
			["TaxiPizzeria", &"taxi_pizzeria", "Taxi stop: Pizza Row", "by the pizzeria and the mini mart"],
			["TaxiTenements", &"taxi_tenements", "Taxi stop: Tenements Pizza", "by the second pizzeria"],
			["TaxiParking", &"taxi_parking", "Taxi stop: Parking Garage", "in front of the parking garage"],
			["TaxiBank", &"taxi_bank", "Taxi stop: Midtown Bank", "at the foot of the bank plaza stairs"],
			["TaxiUnderpass", &"taxi_underpass", "Taxi stop: Underpass Stairs", "by the black market stairs"],
			["TaxiTrash", &"taxi_trash", "Taxi stop: Harbour Basin", "in the harbour basin by the depot"],
			["TaxiKiosk", &"taxi_kiosk", "Taxi stop: Sewer Kiosk", "by the sewer kiosk entrance"],
			["TaxiCarPimp", &"taxi_carpimp", "Taxi stop: Car Pimp", "in front of the Car Pimp"],
			["TaxiEastsideGas", &"taxi_eastside_gas", "Taxi stop: Eastside Gas", "by the far gas station"],
			["TaxiQuay", &"taxi_quay", "Taxi stop: Harbour Warehouse", "across from the harbour warehouse"]]:
		_socket(spec[0], "QuestSockets", spec[1], spec[2], &"taxi", SHAPE_PERSON,
			"Taxi drops the rider here, %s: a clear kerb off the traffic lanes. Facing = -Z. Needed on a new map." % spec[3], 1, -1,
			{"new_map_only": true})
	# Sewers & services.
	_socket("UnderpassSocket", "QuestSockets", &"underpass", "Underpass Stairs", &"services", SHAPE_SPOT,
		"Top of a sewer stair: the \"Sewers\" pin for any step below y -2 (the nearest one wins). One per entrance.", 0, -1,
		{"default_path": "Neighborhood/Underground/UnderpassSocket"})
	_socket("TrashFacilitySocket", "TrashFacility", &"trash_facility", "Trash Dump", &"services", SHAPE_ZONE,
		"Trash Collector: the chute pin at the city dump.", 1, -1,
		{"default_path": "Neighborhood/SouthDocks/TrashFacility/TrashFacilitySocket", "placeable": false,
			"with_scene": "res://scenes/world/heists/trash_facility.tscn"})
	_socket("ScrapDropoff", "SalvageYard/Gameplay", &"salvage_yard", "Salvage Yard drop-off", &"services", SHAPE_ZONE,
		"Scrap Haul / Box Parts end here, at the salvage yard.", 1, -1,
		{"default_path": "Neighborhood/SalvageYard/Gameplay/ScrapDropoff", "placeable": false,
			"with_scene": "res://scenes/world/salvage_yard/salvage_yard.tscn"})
	for spec: Array in [["ClothingShop", "shop_clothing.tscn", "Neighborhood/Buildings/ClothingShop/FittingSpot",
				"res://scenes/world/neighborhood/shops/shop_clothing.tscn", &"clothing_terrace"],
			["DowntownClothing", "downtown_clothing.tscn", "Neighborhood/Buildings/DowntownClothing/FittingSpot",
				"res://scenes/world/downtown/shops/downtown_clothing.tscn", &"clothing_downtown"],
			["LibertyThreads", "downtown_clothing.tscn (second copy)",
				"Neighborhood/Midtown/Buildings/DowntownWest/LibertyThreads/FittingSpot",
				"res://scenes/world/downtown/shops/downtown_clothing.tscn", &"clothing_midtown"]]:
		_socket("FittingSpot", spec[0], &"clothing_fitting", "Fitting spot", &"services", SHAPE_PERSON,
			"Clothing try-on: the buyer stands here, the camera 2.8 m in front. Comes with %s." % spec[1], 0, -1,
			{"default_path": spec[2], "placeable": false, "with_scene": spec[3], "key": "%s/FittingSpot" % spec[0],
				"business": spec[4]})
	# Kastel contacts (ContactPost, found by contact_id) and the delivery yard.
	for spec: Array in [["TinoPost", &"kastel_soldier", "Tino, the first contact (HQ yard)."],
			["MarekPost", &"kastel_sergeant", "Marek (HQ yard)."],
			["ZakariaPost", &"kastel_zakaria", "Zakaria, the builder, inside HQ."],
			["LukaPost", &"kastel_lieutenant", "Luka (by HQ)."],
			["SeraPost", &"kastel_consigliere", "Sera (by HQ)."],
			["IvoPost", &"kastel_underboss", "Ivo (by HQ)."],
			["DedanPost", &"kastel_leader", "Dedan (by HQ)."],
			["AvramPost", &"kastel_boss", "Avram, the boss (by HQ)."],
			["VitoPost", &"kastel_street_boss", "Vito, street boss (HQ parking lot)."],
			["BonesPost", &"kastel_dealer", "Bones, the dealer, on a street corner away from HQ."]]:
		_add({"name": spec[0], "parent": "QuestSockets/GangDistrict",
			"default_path": "Neighborhood/Gameplay/GangDistrict/" + spec[0], "kind": KIND_POST, "id": spec[1],
			"script": CONTACT_POST, "props": {"contact_id": spec[1], "gizmo_extents": 1.4}, "category": &"contacts",
			"shape": SHAPE_PERSON, "max": 1,
			"desc": "Contact post: %s They spawn here once their family rank unlocks. Facing = -Z." % spec[2]})
	_add({"name": "KastelYard", "parent": "QuestSockets/GangDistrict",
		"default_path": "Neighborhood/Gameplay/GangDistrict/KastelYard", "kind": KIND_ZONE, "id": &"kastel_dropoff",
		"scene": GANG_ZONE_SCENE, "props": {"zone_id": &"kastel_dropoff", "zone_kind": 2, "faction": &"kastel"},
		"category": &"contacts", "shape": SHAPE_ZONE, "max": 1,
		"desc": "Hot Wheels car delivery: a stolen car stopped inside this zone counts. Over the HQ yard (scale its Shape child)."})
	_add({"name": "HarbourFlat", "parent": "QuestSockets/GangDistrict", "new_map_only": true,
		"kind": KIND_ZONE, "id": &"harbour_flat",
		"scene": GANG_ZONE_SCENE, "props": {"zone_id": &"harbour_flat", "zone_kind": 1, "faction": &"harbour"},
		"category": &"contacts", "shape": SHAPE_ZONE, "max": 1,
		"desc": "Harbour flat for the Kastel breach job (Knock on Their Door). Origin on a resident flat's floor: picking that flat's door or walking in counts, and the job pin sits on its door. Shape over the flat's rooms."})
	# Shopkeepers (Npc under a `Vendors` folder, found by node name; TurfCatalog.BUSINESSES).
	for spec: Array in [["GroceryVendor", &"grocery_vendor", "Save-Rite Market (shop_grocery)"],
			["GasVendor", &"gas_vendor", "Corner Bodega (shop_bodega)"],
			["ClothingVendor", &"clothing_vendor", "Terrace Threads (shop_clothing)"],
			["GasStationVendor", &"gas_vendor", "Nova Gas & Go (shop_gas_station); the nearest cashier to its pumps"],
			["MartVendor", &"grocery_vendor", "Avenue Mini Mart (downtown_mart)"],
			["HardwareVendor2", &"hardware_vendor", "Downtown Hardware (downtown_hardware); the only hardware vendor, the story's wires and parts"],
			["FurnitureVendor2", &"furniture_vendor", "Downtown Furniture (downtown_furniture)"],
			["PizzaVendor", &"pizza_vendor", "Downtown Pizzeria (downtown_pizzeria)"],
			["ClothingVendor2", &"clothing_vendor", "Downtown Clothing (downtown_clothing)"],
			["PizzaVendorMidtown", &"pizza_vendor", "Midtown Pizza (second downtown_pizzeria)"],
			["ClothingVendorMidtown", &"clothing_vendor", "Liberty Threads (second downtown_clothing)"],
			["GasStationVendorMidtown", &"gas_vendor", "Eastside Gas (second shop_gas_station)"],
			["GunVendorNarrows", &"gun_vendor", "Narrows Guns (narrows_gunshop)"],
			["GasVendorNarrows", &"gas_vendor", "Narrows Bodega (second shop_bodega)"],
			["GroceryVendorQuay", &"grocery_vendor", "Quay Grocery (quay_grocery)"],
			["LaundromatVendor", &"laundromat_manager", "Spin Cycle Laundromat (laundromat); in its back office"]]:
		_add({"name": spec[0], "parent": "QuestSockets/Vendors", "default_path": "Neighborhood/Gameplay/Vendors/" + spec[0],
			"kind": KIND_VENDOR, "id": StringName(spec[0]), "scene": NPC_SCENE, "business": _business_of(spec[0]),
			"props": {"archetype": spec[1], "wander_radius": 0.0, "pinned": true}, "category": &"shops",
			"shape": SHAPE_PERSON, "max": 1,
			"desc": "Shopkeeper of %s. Stand inside that shop, behind the counter, with an ATM within 16 m. Facing = -Z." % spec[2]})
	# The salvage yard's scrapper, for a map that places salvage_garage.tscn on
	# its own (salvage_yard.tscn brings one under its Gameplay node).
	_add({"name": "Scrapper", "parent": "QuestSockets/Vendors", "default_path": "", "new_map_only": true,
		"kind": KIND_VENDOR, "id": &"Scrapper", "scene": NPC_SCENE,
		"props": {"archetype": &"scrapper", "wander_radius": 0.0, "pinned": true}, "category": &"shops",
		"shape": SHAPE_PERSON, "max": 1, "optional": true,
		"desc": "The scrapper (buys scrap and parts, Sell all). Behind the counter in salvage_garage, roller door side in front. Facing = -Z. Not needed when the map uses salvage_yard.tscn (it has its own)."})
	# Graffiti: one pool row.
	_add({"name": "GraffitiSpot", "parent": GRAFFITI_PARENT, "default_path": "", "kind": KIND_GRAFFITI, "id": &"",
		"script": GRAFFITI_SPOT, "props": {"size": 2.4}, "category": &"graffiti", "shape": SHAPE_WALL, "front": 1,
		"max": GRAFFITI_MAX, "optional": true,
		"desc": "A community graffiti spot on a wall face, +Z out of the wall. Click a wall to place; at most %d in the map." % GRAFFITI_MAX})


## The [constant TurfCatalog.BUSINESSES] id whose shopkeeper is [param vendor_name].
static func _business_of(vendor_name: String) -> StringName:
	for b: Dictionary in TurfCatalog.BUSINESSES:
		if String(b["vendor"]) == vendor_name:
			return StringName(b["id"])
	return &""


static func _socket(node_name: String, parent: String, id: StringName, label: String, cat: StringName,
		shape: StringName, desc: String, max_count := 0, front := -1, extra := {}) -> void:
	var r := {"name": node_name, "parent": parent, "kind": KIND_SOCKET, "id": id, "script": QUEST_SOCKET,
		"props": {"socket_id": id, "label": label, "gizmo_extents": 1.4}, "category": cat, "shape": shape,
		"desc": desc, "max": max_count, "front": front}
	if shape in [SHAPE_CAR, SHAPE_VAN]:
		r["front"] = 1 # cars and vans: front = +Z (cargo / rear doors at -Z)
	r.merge(extra, true)
	_add(r)


static func _add(r: Dictionary) -> void:
	var defaults := {"default_path": "", "script": "", "scene": "", "default_scene": "", "props": {}, "front": -1, "max": 0,
		"placeable": true, "with_scene": "", "new_map_only": false, "optional": false, "business": &""}
	r.merge(defaults, false)
	if not r.has("key"):
		r["key"] = "%s/%s" % [r["parent"], r["name"]]
	r["icon"] = SHAPE_ICONS.get(r["shape"], "Marker3D")
	if String(r["default_path"]).is_empty() and not r["new_map_only"] and r["kind"] != KIND_GRAFFITI:
		r["default_path"] = r["key"]
	_rows.append(r)
	_by_key[r["key"]] = r
