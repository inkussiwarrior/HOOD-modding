@tool
class_name TurfDistricts
extends Node

## Optional per-world turf grid. Drop one under a world root and its exports
## replace the matching [TurfCatalog] tables for that world; a world without
## one (the default map) uses the catalog's own grid. Read through
## [method TurfCatalog.columns], [method TurfCatalog.rows],
## [method TurfCatalog.row_floors] and [method TurfCatalog.districts].
##
## The map stays a grid: [member columns] are the west-to-east X lines,
## [member rows] the north-to-south Z lines, [member row_floor] each row's
## ground height for the map outline. Leave an export empty to keep the
## catalog's value.

## The live world's grid, or null.
static var current: TurfDistricts

## Column lines, world X, west to east (n + 1 lines for n columns).
@export var columns: PackedFloat32Array = PackedFloat32Array()
## Row lines, world Z, north to south (n + 1 lines for n rows).
@export var rows: PackedFloat32Array = PackedFloat32Array()
## Ground height of each row, for the map's territory outline.
@export var row_floor: PackedFloat32Array = PackedFloat32Array()
## District cells: `{id, name, col, row, share}` per row, the same shape as
## [constant TurfCatalog.DISTRICTS]. Empty keeps the catalog's 17 districts.
## A cell with no row is outside the turf (nothing playable there).
@export var districts: Array[Dictionary] = []
## The [constant TurfCatalog.BUSINESSES] this world has a shop for:
## `{id}` plus any of `owner`, `name`, `blurb`, `income`, `price` to replace
## the catalog's value on this map. Empty keeps every catalog business; a
## listed world drops the rest from the planner, the shares and shop lookups
## ([method TurfCatalog.businesses]).
@export var businesses: Array[Dictionary] = []

## [member businesses] merged over the catalog rows, built on first use.
var _merged_businesses: Array[Dictionary] = []


func _enter_tree() -> void:
	if not Engine.is_editor_hint():
		current = self


func _exit_tree() -> void:
	if current == self:
		current = null
