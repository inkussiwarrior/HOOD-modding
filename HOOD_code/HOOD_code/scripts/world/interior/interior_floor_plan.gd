@tool
class_name InteriorFloorPlan
extends Resource

## One storey of an [InteriorLayout], drawn as ASCII. The map is
## (2 * rows + 1) lines of (2 * columns + 1) characters. The top line is the
## back of the building (-Z), the bottom line is the street side (+Z).
##
## Odd line, odd column  -> a cell: room letter, or a space for no room.
## Even line, odd column -> the horizontal edge above that cell.
## Odd line, even column -> the vertical edge left of that cell.
## Even line, even column -> corner, ignored (draw '+').
##
## See [InteriorLayout] for the edge legend.

@export_multiline var map: String = "":
	set(value):
		map = value
		emit_changed()
## Room letters on this storey whose ceiling fixtures stay dark.
@export var unlit: String = "":
	set(value):
		unlit = value
		emit_changed()
## Cells (column, row) of this storey with no floor: open to the storey below
## (an atrium under a mezzanine). The cell keeps its room letter, so it still
## gets this storey's ceiling and lights; the storey below gets no ceiling
## there. Rails ([member void_rail_piece]) and slab trim ring the opening
## wherever a floor meets it, except where a flight arrives.
@export var voids: Array[Vector2i] = []:
	set(value):
		voids = value
		emit_changed()
@export var void_rail_piece: String = "stairsRailMetal":
	set(value):
		void_rail_piece = value
		emit_changed()
## Multiplies [member BuildingInterior.finish_tint] on this storey (a cold,
## dark vault floor over a warm lobby).
@export var tint: Color = Color.WHITE:
	set(value):
		tint = value
		emit_changed()
## Ceiling fixture on this storey; empty = [member BuildingInterior.fixture_piece].
@export var fixture_piece: String = "":
	set(value):
		fixture_piece = value
		emit_changed()
## Lamp colour on this storey; alpha 0 = [member BuildingInterior.light_color].
@export var light_color: Color = Color(0, 0, 0, 0):
	set(value):
		light_color = value
		emit_changed()
