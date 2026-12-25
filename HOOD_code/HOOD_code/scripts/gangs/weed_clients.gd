class_name WeedClients
extends RefCounted

## Bones's little black book. One row per buyer the phone can text.
##
## Prices are rolled per client, per in-game day, inside [constant PRICE_MIN]
## / [constant PRICE_MAX]. The list on the phone is just names — the quoted
## price lives on the dossier you open before you hit DEAL. [WeedDeals] owns
## the live numbers; this file is the names and the copy.
##
## Adding a buyer is one row here. They pick up a meet spot from any
## `weed_client` [QuestSocket] in the map, so no per-client placement.

const PRICE_MIN := 650
const PRICE_MAX := 1400
## Most jars a buyer takes in one meet, rolled per client per day like the
## price: never fewer than [constant JARS_MIN], never more than [constant JARS_MAX].
const JARS_MIN := 2
const JARS_MAX := 5

const CLIENTS: Array[Dictionary] = [
	{
		"id": &"client_marguerite",
		"name": "Marguerite",
		"surname": "Delacroix",
		"born": 1984,
		"job": "Dock clerk",
		"address": "Berth 4, south quay",
		"handle": "M — Dockside",
		"blurb": "Pays well. Hates waiting.",
		"model": "res://assets/Characters/AsianGirl.glb",
	},
	{
		"id": &"client_pauly",
		"name": "Pauly",
		"surname": "Kovic",
		"born": 1977,
		"job": "Night porter",
		"address": "Service stair, block C",
		"handle": "P — Night shift",
		"blurb": "Buys whatever is in your hand.",
		"model": "res://assets/Characters/JacketGuy.glb",
	},
	{
		"id": &"client_ines",
		"name": "Ines",
		"surname": "Varga",
		"born": 1991,
		"job": "Bookkeeper",
		"address": "Second floor, east wing",
		"handle": "I — Second floor",
		"blurb": "Checks the jar first.",
		"model": "res://assets/Characters/AsianGirl.glb",
	},
	{
		"id": &"client_okon",
		"name": "Okon",
		"surname": "Adeyemi",
		"born": 1986,
		"job": "Mechanic",
		"address": "Garage row, bay 2",
		"handle": "O — Garage row",
		"blurb": "Always pays.",
		"model": "res://assets/Characters/AfricanShortsGuy.glb",
	},
	{
		"id": &"client_vess",
		"name": "Vess",
		"surname": "—",
		"born": 1993,
		"job": "Unlisted",
		"address": "No fixed address",
		"handle": "V — No last name",
		"blurb": "Don't ask questions.",
		"model": "res://assets/Characters/CyanShirtGuy.glb",
	},
	{
		"id": &"client_toma",
		"name": "Toma",
		"surname": "Petrovic",
		"born": 1982,
		"job": "Market stall",
		"address": "Plaza side, third table",
		"handle": "T — Plaza side",
		"blurb": "Lowballs. Always around.",
		"model": "res://assets/Characters/WhiteGuy.glb",
	},
]


static func client(id: StringName) -> Dictionary:
	for row: Dictionary in CLIENTS:
		if StringName(row.get("id", &"")) == id:
			return row
	return {}


static func has_client(id: StringName) -> bool:
	return not client(id).is_empty()


static func client_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for row: Dictionary in CLIENTS:
		out.append(StringName(row.get("id", &"")))
	return out


static func display_name(id: StringName) -> String:
	return String(client(id).get("name", "Unknown"))


static func surname(id: StringName) -> String:
	return String(client(id).get("surname", ""))


static func full_name(id: StringName) -> String:
	var last := surname(id)
	if last.strip_edges() == "" or last == "—":
		return display_name(id)
	return "%s %s" % [display_name(id), last]


static func born_year(id: StringName) -> int:
	return int(client(id).get("born", 0))


static func job(id: StringName) -> String:
	return String(client(id).get("job", ""))


static func address(id: StringName) -> String:
	return String(client(id).get("address", ""))


static func handle(id: StringName) -> String:
	return String(client(id).get("handle", ""))


static func blurb(id: StringName) -> String:
	return String(client(id).get("blurb", ""))


static func model_path(id: StringName) -> String:
	return String(client(id).get("model", ""))


## Same client, same day, same number on every peer.
static func roll_price(id: StringName, day: int) -> int:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%s|%d" % [String(id), maxi(day, 1)])
	return rng.randi_range(PRICE_MIN, PRICE_MAX)


## Today's jar cap for [param id]: same client, same day, same cap on every
## peer, so the phone's picker never shifts while you browse.
static func roll_jars(id: StringName, day: int) -> int:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%s|%d|jars" % [String(id), maxi(day, 1)])  # NO_TRANSLATE
	return rng.randi_range(JARS_MIN, JARS_MAX)
