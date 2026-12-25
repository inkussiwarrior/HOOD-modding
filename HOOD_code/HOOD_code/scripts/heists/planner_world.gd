@tool
class_name PlannerWorld
extends Node

## Optional per-world Mission Planner data. Drop one under a world root and its
## exports replace or extend the matching [HeistCatalog] rows for that world;
## a world without one (the default map) uses the catalog as it is. Read
## through [method HeistCatalog.real_estate_rows], [method HeistCatalog.property],
## [method HeistCatalog.heists], [method HeistCatalog.heist],
## [method HeistCatalog.area_name] and [method picture].
##
## Same idea as [member TurfDistricts.businesses] for the shops: the catalog
## keeps the old map's rows, a world names the ones it really has and gives
## them its own streets.

## The listing key a world never replaces on a catalog row: the catalog owns
## every property's price (Hot Fixes 0.14.24, prices x1.5 in one place).
const PRICE_KEY := "price"
## The heist row key a world never replaces: the catalog's lore about the
## place (Brookhatten's older per-job lines described the job's steps).
const LORE_KEY := "blurb"

## The live world's planner data, or null.
static var current: PlannerWorld

## REAL ESTATE listings on this map. `{id}` plus any
## [constant HeistCatalog.REAL_ESTATE] key to replace on this map (`name`,
## `blurb`, `building`, `apt`). An id the catalog has not got is a new
## row and needs `name`, `kind`, `building` and `price` itself. A catalog row's
## `price` always wins ([constant PRICE_KEY]): the catalog owns what a listing
## costs, so a price here only counts on a new row. `building` is
## a path from the world root here (`City/Interiors/building_02`). Empty keeps
## every catalog row; a listed world drops the buyable rows it does not list
## (the always-owned ones, Kastel HQ and the crib, stay either way).
## A garage scene's doors carry its first copy's listing id; a copy listed
## under another id claims it ([method RealEstate.listing_holding]).
@export var listings: Array[Dictionary] = []
## Text for this map's heists and territory missions: `{id}` plus any of
## `name`, `area` (the MISSIONS marquee kicker: the turf district the job is
## in). Rows not listed keep the catalog's text. A `blurb` here is ignored:
## the place's lore is the catalog row's on every map ([constant LORE_KEY]).
## A job whose [HeistSite] or sockets this map lacks is hidden from the
## planner whatever this says ([method Heists.site_placed]).
@export var heists: Array[Dictionary] = []
## Sub-folder for this map's planner pictures: a catalog picture
## `res://assets/UI/<dir>/<id>.png` reads `res://assets/UI/<dir>/<folder>/<id>.png`
## here (listings, shops, heists, missions), so every map keeps its own shots
## (`tools/estate_pictures.tscn -- --world=<name>` renders them). Empty uses
## the catalog's pictures.
@export var picture_folder: String = ""
## Street names the NEWZWORLD headlines pick from on this map. Empty keeps
## the planner's own list.
@export var news_streets: PackedStringArray = PackedStringArray()

## [member listings] merged over the catalog rows, built on first use.
var _merged_listings: Array[Dictionary] = []
## Every [constant HeistCatalog.HEISTS] row with [member heists] merged in.
var _merged_heists: Array[Dictionary] = []


func _enter_tree() -> void:
	if not Engine.is_editor_hint():
		current = self


func _exit_tree() -> void:
	if current == self:
		current = null


## [param path] on the live world: the same file name in its
## [member picture_folder], or [param path] itself without one.
static func picture(path: String) -> String:
	var world := current
	if world == null or world.picture_folder.is_empty() or path.is_empty():
		return path
	return "%s/%s/%s" % [path.get_base_dir(), world.picture_folder, path.get_file()]


## The live world's REAL ESTATE rows: [param catalog] as it is without a
## [PlannerWorld] (or one with no [member listings]), else the always-owned
## rows plus this world's listings merged over their catalog rows, in
## [member listings] order. Pictures go through [method picture].
static func listing_rows(catalog: Array[Dictionary]) -> Array[Dictionary]:
	var world := current
	if world == null:
		return catalog
	if not world._merged_listings.is_empty():
		return world._merged_listings
	if world.listings.is_empty() and world.picture_folder.is_empty():
		return catalog
	var out: Array[Dictionary] = []
	var listed: Dictionary = {}
	for local: Dictionary in world.listings:
		listed[StringName(local.get("id", &""))] = true
	for row: Dictionary in catalog:
		var id := StringName(row.get("id", &""))
		if world.listings.is_empty() or (bool(row.get("owned", false)) and not listed.has(id)):
			out.append(_pictured(row.duplicate()))
	for local: Dictionary in world.listings:
		var id := StringName(local.get("id", &""))
		var merged: Dictionary = {}
		for row: Dictionary in catalog:
			if StringName(row.get("id", &"")) == id:
				merged = row.duplicate()
				break
		var price: Variant = merged.get(PRICE_KEY)
		merged.merge(local, true)
		if price != null:
			merged[PRICE_KEY] = price
		merged["id"] = id
		if not merged.has("picture"):
			merged["picture"] = "res://assets/UI/RealEstate/%s.png" % id
		out.append(_pictured(merged))
	world._merged_listings = out
	return out


## Every heist and mission row of [param catalog] with this world's
## [member heists] text and pictures; [param catalog] itself on a world
## without any.
static func heist_rows(catalog: Array[Dictionary]) -> Array[Dictionary]:
	var world := current
	if world == null or (world.heists.is_empty() and world.picture_folder.is_empty()):
		return catalog
	if not world._merged_heists.is_empty():
		return world._merged_heists
	var local_by_id: Dictionary = {}
	for local: Dictionary in world.heists:
		local_by_id[StringName(local.get("id", &""))] = local
	var out: Array[Dictionary] = []
	for row: Dictionary in catalog:
		var merged := row.duplicate()
		var id := StringName(row.get("id", &""))
		if local_by_id.has(id):
			merged.merge(local_by_id[id], true)
			merged["id"] = id
			if row.has(LORE_KEY):
				merged[LORE_KEY] = row[LORE_KEY]
		out.append(_pictured(merged))
	world._merged_heists = out
	return out


static func _pictured(row: Dictionary) -> Dictionary:
	if row.has("picture"):
		row["picture"] = picture(String(row["picture"]))
	return row
