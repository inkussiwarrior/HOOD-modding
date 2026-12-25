@tool
class_name InteriorLayout
extends Resource

## Floor plans for a [BuildingInterior]. The same layout can be shared by any
## number of building scenes; the builder stretches the grid to each shell.
##
## Cells: a letter is a room. Neighbouring cells with the same letter are one
## room. The lower-case letter picks the finish from [member styles] (falling
## back to [constant DEFAULT_STYLES]), so "r" and "R" look alike but are two
## separate rooms with a wall between them. A space is no room at all.
##
## Edges:
##   ' '  auto: wall when the two sides are different rooms, open otherwise.
##        On the outer boundary this lines the shell with the room's wall.
##   '-' '|' '#'  wall.
##   '.'  open (no wall, even between different rooms or on the boundary).
##   'D'  door: a swinging [member BuildingInterior.door_scene].
##   'P'  entry door: same, using [member BuildingInterior.entry_door_scene].
##   'd'  doorway: frame only, no panel.
##   'A'  arch.
##   'W'  window. On the boundary it has glass; inside it is an open hatch.
##   'C'  window with curtains.
##   'V'  vault opening: the wall with a square hole [member vault_opening] wide
##        and high in its middle, for a big door hung by hand (metal_door.tscn).
##   'E'  shell opening: the boundary is lined around the holes listed in
##        [member BuildingInterior.shell_openings] (street doors and the like).

## Floor, wall and ceiling piece suffixes from the ApartmentFurniturePSX kit.
const DEFAULT_STYLES := {  # NO_TRANSLATE
	"l": ["Marble", "Marble", "Plaster"],       # lobby
	"h": ["Wood2", "Plaster2", "Plaster"],      # hallway / stair hall
	"m": ["Carpet2", "Wood", "Wood"],           # office
	"x": ["Stone", "Brick", "Concrete"],        # service / laundry
	"r": ["Wood", "Wallpaper", "Plaster3"],     # living room
	"q": ["Carpet2", "Wallpaper2", "Wood"],     # living room, alt
	"k": ["Tiles", "Plaster3", "Plaster"],      # kitchen
	"b": ["Carpet", "Wallpaper2", "Plaster2"],  # bedroom
	"n": ["Wood2", "Plaster", "Plaster2"],      # bedroom, alt
	"t": ["Tiles", "Tiles", "Tiles"],           # bathroom
	"s": ["Stone", "Brick", "Concrete"],        # stairwell
}

@export_range(1, 16) var columns: int = 4:
	set(value):
		columns = value
		emit_changed()
@export_range(1, 16) var rows: int = 4:
	set(value):
		rows = value
		emit_changed()
## Bottom storey first.
@export var floors: Array[InteriorFloorPlan] = []:
	set(value):
		floors = value
		emit_changed()
@export var stairs: Array[InteriorStair] = []:
	set(value):
		stairs = value
		emit_changed()
## Extra or replacement finishes: lower-case letter -> [floor, wall, ceiling].
@export var styles: Dictionary = {}:
	set(value):
		styles = value
		emit_changed()
## A ceiling fixture in every n-th cell of a room; every room gets at least one.
@export_range(1, 4) var light_every: int = 1:
	set(value):
		light_every = value
		emit_changed()


## Width and height (metres) of the hole a 'V' edge leaves in its wall.
@export var vault_opening: Vector2 = Vector2(1.8, 3.7):
	set(value):
		vault_opening = value
		emit_changed()


func style_for(room: String) -> PackedStringArray:
	var key := room.to_lower()
	var row: Variant = styles.get(key, DEFAULT_STYLES.get(key, DEFAULT_STYLES["h"]))
	return PackedStringArray(row)
