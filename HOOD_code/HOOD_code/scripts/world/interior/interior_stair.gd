@tool
class_name InteriorStair
extends Resource

## A straight flight that climbs exactly one storey. It sits on [member storey]
## and cuts a hole in the floor above. Rails ring the hole on every side that
## is not a wall, another flight or the landing it arrives on.

enum Dir { NORTH, EAST, SOUTH, WEST }
## Which half of the cell the flight runs in. LOW is the west half for
## north/south flights and the north half for east/west flights.
enum Lane { FULL, LOW, HIGH }

@export var storey: int = 0:
	set(value):
		storey = value
		emit_changed()
## Cell (column, row) holding the bottom step.
@export var start_cell: Vector2i = Vector2i.ZERO:
	set(value):
		start_cell = value
		emit_changed()
## Direction of travel going up.
@export var direction: Dir = Dir.NORTH:
	set(value):
		direction = value
		emit_changed()
@export_range(1, 4) var length_cells: int = 2:
	set(value):
		length_cells = value
		emit_changed()
@export var lane: Lane = Lane.FULL:
	set(value):
		lane = value
		emit_changed()
## Metres the steps and guards stop short of the cell edge on the lane's outer
## side (both sides for FULL), so a flight along an outside wall does not show
## through it. The floor hole and its rails stay where they are; the hole's
## slab trim on that side is left out (the wall is there).
@export_range(0.0, 0.5, 0.01) var inset: float = 0.0:
	set(value):
		inset = value
		emit_changed()
@export var stair_piece: String = "stairsWood":
	set(value):
		stair_piece = value
		emit_changed()
@export var guard_piece: String = "stairsGuardWood":
	set(value):
		guard_piece = value
		emit_changed()
@export var rail_piece: String = "stairsRailWood":
	set(value):
		rail_piece = value
		emit_changed()
