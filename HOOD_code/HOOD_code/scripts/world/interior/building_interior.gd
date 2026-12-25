@tool
class_name BuildingInterior
extends Node3D

## Walkable interior for a building shell, generated from an [InteriorLayout]
## out of the ApartmentFurniturePSX modular kit.
##
## [member interior_min] / [member interior_max] bound the shell's hollow in
## this node's space. The layout grid is stretched to fill it, one storey per
## floor plan, so a 4 m kit cell becomes whatever the shell allows. Floors,
## ceilings, walls, stairs and window frames merge into one mesh and one
## collision body per storey; doors are real swing doors.
##
## Generated nodes are rebuilt on load and never saved. Furniture and decor are
## ordinary children under [member furnishing_paths]. Decor without collision
## of its own gets a box at runtime.
##
## In game the interior only renders while the camera is within
## [member activation_distance] of the hollow; street doors always show.
## Asleep, its floors collide with nothing, so bodies left inside fall through.
## Awake, the furniture only draws within [member inside_view_distance], and
## nothing inside casts a sun shadow (the shell does).
##
## Inside and outside are lit apart on render layers (see [constant
## STOREY_LAYER]): the Sun and outside lights skip the insides, inside lamps
## skip the street. Outer-edge walls get a one-sided outside skin on layer 1
## where a shell opening shows them to the street.

## Furniture is baked and the flats indexed; ownership can apply now.
signal furnished

const GROUP := &"building_interior"
const PlayerViews := preload("res://scripts/core/player_views.gd")
const CELL := 4.0
## Room letters that are shared halls, not somebody's room ([InteriorLayout]
## lobby, hallway, stairwell); "" is no room (the street side of the grid).
const HALLS: PackedStringArray = ["", "l", "h", "s"]
## Meta on shop furniture kept out of the bake ([method _tag_shop_fixtures]).
const SHOP_FIXTURE := &"shop_fixture"
## Names (node or scene file) that are part of the building, not the fit-out.
## The shop radio stays too: the music plays on in a shop the crew fitted out.
const SHOP_KEEP_PATTERN := "(?i)(wall|floor|ceiling|door|window|stair|roof|pillar|column|beam|trim|skirt|lamp|light|sign|vent|pipe|arch|rail|counter|checkout|register|till|desk|computer|safe|shell|storefront|entrance|awning|neon|radio)"
## Furniture this close to the shopkeeper (the counter) or the store computer
## (the manager desk and chair) stays when a bought shop is cleared.
const SHOP_COUNTER_KEEP := 1.7
const SHOP_DESK_KEEP := 1.8
## Furnishing that stays when the household buys the place (a flat, a whole
## building, a garage): the building's own structure and fittings, by the
## start of the node's name or of its scene file's name (ceiling lights,
## radiators, breaker boxes, lot lines, a mezzanine's beam, columns and
## rails), plus every kit geometry piece ([constant PROPERTY_KEEP_FOLDER]).
## Everything else in the bought rooms (furniture, clutter, rugs, paintings,
## bins, a wall shelf, a doormat, a floor lamp) goes ([method set_flat_owned]).
const PROPERTY_KEEP_PATTERN := "(?i)^(ceiling|wall(?![ _]?shelf)|floor(?![ _]?lamp)|stair|rail|beam|column|pillar|radiator|breaker|fuse|switch|sign|vent|pipe|lot ?_?line|window|door(?![ _]?mat)|roof|trim|skirt|arch)"  # NO_TRANSLATE
## Kit structure (walls, floors, ceilings, stairs, rails) placed as furnishing.
const PROPERTY_KEEP_FOLDER := "/geometry/"
## The flat index a baked group or a live item is filed under when no
## purchase ever clears it: fittings ([constant PROPERTY_KEEP_PATTERN]) and
## anything outside the hollow (facade, porch, street side).
const FIXTURE_APT := -3
## Scene folder of the game's props: one placed straight under a building
## (not under [member furnishing_paths]) is furnishing too.
const PROP_SCENES := "res://scenes/props/"
## Inside and outside are lit apart (no light here casts an omni shadow, so a
## lamp would otherwise shine through walls). The insides (storeys, furniture,
## decor, inner doors, hand-built floors and ceilings) render on their
## storey's layer (11..18, wrapping; a hand-built shell is storey 0). Inside
## lamps reach that one layer plus layer 1, so they stay out of the rooms above
## and below; the Sun and outside lights leave [constant INTERIOR_MASK] out.
const STOREY_LAYER := 11
const STOREY_LAYERS := 8
## Every inside layer ("Interior storey 0..7" in the project's layer names).
const INTERIOR_MASK := ((1 << STOREY_LAYERS) - 1) << (STOREY_LAYER - 1)
## Layer 1: the street, the shells' outsides, street doors, and everything that
## moves between inside and out (characters, held items, pickups, loose and
## placed props), so it is lit by whatever lamp is near.
const SHARED_LAYER := 1
## Layer 19 ("First-person view"): every mesh under the local player's eye
## camera (FP arms, gun viewmodels, the item in hand, the phone), stamped by
## [method Player._stamp_fp_layer]. Only that camera draws it; the map, the
## planner's map, cinematics and table cameras leave it out
## ([method without_fp]). Lit like layer 1 ([method inside_lamp_mask]).
const FP_LAYER := 19
const FP_MASK := 1 << (FP_LAYER - 1)
## Cull mask for the Sun, street lamps and other outside lights.
const OUTSIDE_LIGHT_MASK := 0xFFFFFFFF & ~INTERIOR_MASK
## Pieces of a hand-built shell (node or scene name) that only face inward:
## floors, ceilings and `Lining*` walls (the inner face of an outer wall whose
## outside is a separate layer-1 piece, so the Sun never lights the room).
const SHELL_INWARD_PATTERN := "(?i)^(floor|ceiling|lining)"
## Half width of the filler that closes wall ends and corners, just behind the
## 0.1 inset of wall pieces (kit units).
const POST := 0.095
## Yaw that turns a piece's +Z toward each side: N, E, S, W.
const SIDE_YAW: Array[float] = [PI, PI * 0.5, 0.0, -PI * 0.5]
const SIDE_DIR: Array[Vector3] = [Vector3.FORWARD, Vector3.RIGHT, Vector3.BACK, Vector3.LEFT]
## floorHalf / ceilingHalf cover the north half. Quadrants: 0 NW, 1 NE, 2 SW, 3 SE.
const HALVES := [[0, 1, 0.0], [2, 3, PI], [0, 2, PI * 0.5], [1, 3, -PI * 0.5]]
const CURTAINS: Array[String] = ["props/windowCurtains", "props/windowCurtains2",
		"props/windowCurtains3", "props/windowCurtains4"]
const ACTIVATION_INTERVAL := 0.25
## Auto [member inside_view_distance] for layout buildings that are not shops.
const INSIDE_VIEW_AUTO := 10.0
## Extra distance before the insides stop drawing again.
const INSIDE_VIEW_MARGIN := 2.0
## Holder of the movable props lifted out of the furniture / decor
## ([method _lift_loose_props]).
const LOOSE_HOLDER := "LooseProps"

enum Edge { NONE, WALL, DOOR, ENTRY, DOORWAY, ARCH, WINDOW, CURTAIN, SHELL, VAULT }

## Built data per layout + shell, shared by every instance at runtime.
static var _cache: Dictionary = {}
static var _scaled: Dictionary = {}
## Baked static furnishing per scene + furnishing signature.
static var _baked: Dictionary = {}
## A lifted prop's path before the lift (absolute) -> the prop, so a save
## written before props were lifted still finds them ([method loose_prop_was]).
static var _loose_was: Dictionary = {}

@export var layout: InteriorLayout:
	set(value):
		layout = value
		_queue_rebuild()
## Hollow of the shell, local space.
@export var interior_min := Vector3(0.904, 0.0, -13.499):
	set(value):
		interior_min = value
		_queue_rebuild()
@export var interior_max := Vector3(15.313, 13.088, -0.27):
	set(value):
		interior_max = value
		_queue_rebuild()
## Holes in the shell (local space, spanning the wall's thickness). 'E' edges
## are lined around them and floor-level ones get a door.
@export var shell_openings: Array[AABB] = []:
	set(value):
		shell_openings = value
		_queue_rebuild()

@export_group("Pieces")
@export var door_scene: PackedScene:
	set(value):
		door_scene = value
		_queue_rebuild()
@export var entry_door_scene: PackedScene:
	set(value):
		entry_door_scene = value
		_queue_rebuild()
## Hung in floor-level shell openings, stretched to fit them.
@export var shell_door_scene: PackedScene:
	set(value):
		shell_door_scene = value
		_queue_rebuild()
@export var shell_doors := true:
	set(value):
		shell_doors = value
		_queue_rebuild()
## Street doors stop rendering past this distance (0 = never).
@export var street_door_view_distance := 160.0
@export var window_piece := "WindowWood":
	set(value):
		window_piece = value
		_queue_rebuild()
@export var doorway_piece := "doorWood":
	set(value):
		doorway_piece = value
		_queue_rebuild()
@export var fixture_piece := "props/ceilingLight":
	set(value):
		fixture_piece = value
		_queue_rebuild()

@export_group("Lighting")
@export var ceiling_lights := true:
	set(value):
		ceiling_lights = value
		_queue_rebuild()
@export var light_color := Color(1.0, 0.86, 0.68):
	set(value):
		light_color = value
		_queue_rebuild()
@export var light_energy := 1.1:
	set(value):
		light_energy = value
		_queue_rebuild()
## Light range as a multiple of the larger cell side.
@export var light_range := 1.35:
	set(value):
		light_range = value
		_queue_rebuild()
@export var light_fade_distance := 40.0
## A wall switch beside each lit room's door turns that room's lights on and off.
@export var light_switches := true:
	set(value):
		light_switches = value
		_queue_rebuild()
## Multiplies the albedo of every generated wall, floor and ceiling (grime).
@export var finish_tint := Color.WHITE:
	set(value):
		finish_tint = value
		_queue_rebuild()

@export_group("Furnishing")
## Children whose meshes move onto their storey's light layer at runtime.
@export var furnishing_paths: Array[NodePath] = [^"Furniture", ^"Decor"]
## Children here without collision get a box at runtime.
@export var decor_path: NodePath = ^"Decor"
@export var view_distance := 80.0
## In game, furnishing without scripts, lights or moving bodies merges into one
## mesh and one collision soup per storey, shared by every copy of this scene.
@export var bake_static_furnishing := true
## Hand-built shells (walls, roof, signs) baked the same way but never put to
## sleep or distance-culled, so the building still reads from down the street.
@export var shell_bake_paths: Array[NodePath] = []
## Lived-in flats: only furniture worth walking around (beds, couches,
## wardrobes, shelving) collides, so residents and the navmesh get floor
## between the TVs, chairs, boxes and side tables. See [method blocks_walk].
@export var walkable_clutter := false
## Placed inside another scene (the city), the editor only shows the shell so
## a hundred furnished buildings stay light. Tick to see this one furnished;
## reopen the scene afterwards. Editable-children instances always show.
@export var editor_preview := false

@export_group("Residents")
## Apartment ('P') doors start locked and need picking; residents carry keys.
## Also what makes the flats lived in: residents and searchable stashes.
@export var lock_entry_doors := false
## Share of apartments with someone living in them.
@export_range(0.0, 1.0) var occupancy := 0.55

@export_group("Activation")
## Camera distance from the hollow within which the interior renders.
## 0 keeps it on all the time.
@export var activation_distance := 35.0
## Extra distance before it switches off again, so it doesn't flicker at the edge.
@export var activation_margin := 5.0
## While awake, the furniture and decor only draw with this peer's camera
## within this distance of the hollow (times the View distance scale); past it
## the floors, walls, ceilings, doors and lights still draw, and everything
## keeps simulating and colliding. Shell windows are opaque, so from the
## street the insides only show through door openings. -1 = auto:
## [constant INSIDE_VIEW_AUTO] for flats and offices, always for shops (their
## shelves show through the storefront) and hand-built shells. 0 = always.
@export var inside_view_distance := -1.0

@export_tool_button("Rebuild Interior", "Reload") var rebuild_button: Callable = _rebuild_fresh

## Server: NPCs are working inside with no player near (a flat raid), so the
## floors must keep colliding. [method hold_awake] counts holders.
var _held_awake := 0

var _generated: Node3D
var _exterior: Node3D
var _active := true
## Furniture and decor drawn while awake ([method _show_contents]).
var _contents_drawn := true
## [method inside_reach] when [member inside_view_distance] is auto; 0 (always)
## until furnished.
var _inside_auto := 0.0
var _activation_ready := false
var _queued := false
var _bound: Array[Resource] = []

# Parsed layout in kit space: 4 m cells, +X east, +Z south, storey f at y 4f.
var _cols := 0
var _rows := 0
var _levels := 0
var _k := Transform3D.IDENTITY
var _rooms: Array[PackedStringArray] = []
var _h: Array[PackedStringArray] = []
var _v: Array[PackedStringArray] = []
var _holes: Array[PackedByteArray] = []
var _flights: Array = []
var _shell_done: Dictionary = {}
## This copy's built data (shared with every copy of the layout) and its doors,
## index for index with data["doors"] (null where none was hung).
var _data: Dictionary = {}
var _door_nodes: Array[Node3D] = []
## Per flat, building space: "beds" / "seats" (pose, sides), "stashes".
var _apt_props: Array[Dictionary] = []
var _residents: Node
var _furnished := false
## Bought by the household: flat index -> true. -1 = halls and lobby.
var _owned_flats: Dictionary = {}
var _shop_checked := false
var _shop_business: StringName = &""
## Shop floor furniture that a bought shop clears ([method set_shop_bare]).
var _shop_fixtures: Array[Node3D] = []
var _shop_bare := false
## Scripted furniture and stashes per flat (index -> Array of Node3D), so a
## bought flat can hand them back after a household wipe.
var _flat_items: Dictionary = {}
var _flat_parents: Dictionary = {}
## One holder per lifted movable prop ([method _lift_loose_props]).
var _loose_slots: Array[Node3D] = []
var _keep_re: RegEx
## Hand-built flights, world space `{"foot", "head"}`, read before the shell
## bake frees them ([method _capture_hand_stairs]).
var _hand_stairs: Array[Dictionary] = []


## Interiors start dormant in game: nothing under them processes, collides or
## lights up until someone comes close. Runs before the children enter the
## tree, so their bodies are never handed to the physics server at load.
func _enter_tree() -> void:
	if Engine.is_editor_hint():
		return
	if _activation_ready:
		if is_node_ready() and ticks_activation():
			ActivationTicker.join(self)
		return
	_activation_ready = true
	_assign_inside_layers()
	if activation_distance <= 0.0:
		return
	_active = false
	for path: NodePath in furnishing_paths:
		var node := get_node_or_null(path) as Node3D
		if node != null:
			_set_awake(node, false)


func _ready() -> void:
	if Engine.is_editor_hint() and not _editor_full():
		for path: NodePath in furnishing_paths:
			var node := get_node_or_null(path)
			if node != null:
				node.free()
		return
	if not Engine.is_editor_hint():
		_layer_furnishing(true)
	rebuild()
	if not Engine.is_editor_hint():
		add_to_group(GROUP)
	if ticks_activation():
		_lift_loose_props()
		_update_activation()
		ActivationTicker.join(self)
	if not Engine.is_editor_hint():
		_finish_furnishing.call_deferred()


## True when this interior wakes and sleeps by distance (checked every
## [constant ACTIVATION_INTERVAL] by the shared ticker).
func ticks_activation() -> bool:
	return not Engine.is_editor_hint() and activation_distance > 0.0


## One node checks every distance-woken interior, a slice per frame, each once
## per [constant ACTIVATION_INTERVAL], so the ~100 interiors cost no per-frame
## callback of their own. Same on host and clients.
class ActivationTicker extends Node:
	static var _node: ActivationTicker
	var _list: Array[BuildingInterior] = []
	var _next := 0
	var _owed := 0.0

	static func join(b: BuildingInterior) -> void:
		if _node == null or not is_instance_valid(_node):
			_node = ActivationTicker.new()
			_node.name = "InteriorActivation"
			b.get_tree().root.add_child.call_deferred(_node)
		if not _node._list.has(b):
			_node._list.append(b)

	static func leave(b: BuildingInterior) -> void:
		if _node != null and is_instance_valid(_node):
			_node._list.erase(b)

	func _process(delta: float) -> void:
		var n := _list.size()
		if n == 0:
			_owed = 0.0
			return
		_owed = minf(_owed + n * delta / ACTIVATION_INTERVAL, n)
		while _owed >= 1.0:
			_owed -= 1.0
			_next = (_next + 1) % _list.size()
			_list[_next]._update_activation()


## The edited scene's own root has no owner; only copies placed in another
## scene go light. An interior authored as a plain child of the open scene
## (the black market's `Store`) is not a copy: its furniture is saved with
## that scene, so freeing it here would delete it on the next save.
func _editor_full() -> bool:
	if editor_preview or owner == null:
		return true
	if scene_file_path.is_empty():
		return owner.owner == null or owner.owner.is_editable_instance(owner)
	return owner.is_editable_instance(self)


func is_interior_active() -> bool:
	return _active


## True when [param world] is inside the hollow, grown by [param margin].
func holds_point(world: Vector3, margin: float = 0.0) -> bool:
	var local := to_local(world)
	var grow := Vector3.ONE * margin
	return local == local.clamp(interior_min - grow, interior_max + grow)


## The interior whose hollow holds [param world], or null.
static func around(world: Vector3, tree: SceneTree) -> BuildingInterior:
	if tree == null:
		return null
	for node: Node in tree.get_nodes_in_group(GROUP):
		var b := node as BuildingInterior
		if b != null and b.holds_point(world):
			return b
	return null


## True while the furniture and decor draw (awake, and this peer's camera
## within [member inside_view_distance]).
func is_interior_drawn() -> bool:
	return _active and _contents_drawn


## Wakes or puts to sleep everything inside the shell except the street doors.
## Asleep, nodes stay in the tree (saves and RPCs still find them) but render,
## process and collide with nothing. Awake, the furniture still only draws
## while [method is_interior_drawn].
func set_interior_active(on: bool) -> void:
	_active = on
	if _generated != null:
		_set_awake(_generated, on)
	for path in furnishing_paths:
		var node := get_node_or_null(path) as Node3D
		if node != null:
			_set_awake(node, on, on and _contents_drawn)
	_update_loose()


func _set_awake(node: Node3D, on: bool, shown: bool = on) -> void:
	node.visible = shown
	if not Engine.is_editor_hint() and activation_distance > 0.0:
		node.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED


## Draw-only switch for the furniture and decor: they keep processing and
## colliding (residents, shops, raids, stashes all still work). Inner doors
## stay drawn: they show through the street door from far off, and cost little.
func _show_contents(on: bool) -> void:
	_contents_drawn = on
	if not _active:
		return
	for path in furnishing_paths:
		var node := get_node_or_null(path) as Node3D
		if node != null:
			node.visible = on
	_update_loose()


## Movable props ([WorldProp]: trash bags, boxes, barrels) placed under the
## furniture or decor get carried, thrown and knocked out into the street, but
## the furniture's draw and sleep switches kept them: a lobby bag set down
## past [method inside_reach] showed its "Hold" prompt with nothing drawn, and
## past [member activation_distance] it dropped out of the world (out of a
## van's cargo bay too). At load, on every peer alike (so paths match for RPCs
## and saves), each one moves into a holder of its own under
## [constant LOOSE_HOLDER], and [method _update_loose] switches the holder:
## inside the hollow like the furniture, outside always drawn and awake. Its
## meshes go back on [constant SHARED_LAYER], lit outside as well as in.
func _lift_loose_props() -> void:
	var found: Array[Node] = []
	for path: NodePath in furnishing_paths:
		var root := get_node_or_null(path)
		if root != null:
			found.append_array(root.find_children("*", "WorldProp", true, false))
	if found.is_empty():
		return
	var holder := Node3D.new()
	holder.name = LOOSE_HOLDER
	add_child(holder)
	for node: Node in found:
		var prop := node as WorldProp
		# One inside another movable prop goes along with it.
		if prop == null or _inside_world_prop(prop):
			continue
		_loose_was[String(prop.get_path())] = prop
		var slot := Node3D.new()
		slot.name = String(get_path_to(prop)).replace("/", "_").validate_node_name()
		slot.visible = false
		slot.process_mode = Node.PROCESS_MODE_DISABLED
		holder.add_child(slot)
		prop.reparent(slot)
		# Layer 1 like every prop that moves in and out (see SHARED_LAYER):
		# on a storey layer it went unlit by the sun and street lamps outside.
		for gi: Node in prop.find_children("*", "GeometryInstance3D", true, false):
			(gi as GeometryInstance3D).layers = SHARED_LAYER
		_loose_slots.append(slot)


func _inside_world_prop(prop: Node) -> bool:
	var up := prop.get_parent()
	while up != null and up != self:
		if up is WorldProp:
			return true
		up = up.get_parent()
	return false


## The lifted prop saved at [param old_path] (absolute, as it was before the
## lift), or null.
static func loose_prop_was(old_path: String) -> Node:
	var prop: Variant = _loose_was.get(old_path)
	return prop as Node if is_instance_valid(prop) else null


## The interior [param prop] was lifted out of ([method _lift_loose_props]),
## or null.
static func loose_home(prop: Node) -> BuildingInterior:
	var slot := prop.get_parent() if prop != null else null
	var holder := slot.get_parent() if slot != null else null
	if holder == null or String(holder.name) != LOOSE_HOLDER:
		return null
	return holder.get_parent() as BuildingInterior


## Each lifted prop's holder: inside the hollow it draws and sleeps with the
## furniture, outside it is always drawn and awake.
func _update_loose() -> void:
	for slot: Node3D in _loose_slots:
		if slot.get_child_count() == 0:
			continue
		var prop := slot.get_child(0) as Node3D
		var out := not holds_point(prop.global_position + Vector3.UP * 0.2)
		var shown := out or (_active and _contents_drawn)
		if slot.visible != shown:
			slot.visible = shown
		var mode := Node.PROCESS_MODE_INHERIT if out or _active else Node.PROCESS_MODE_DISABLED
		if slot.process_mode != mode:
			slot.process_mode = mode


## Camera distance within which the insides draw (0 = always while awake).
func inside_reach() -> float:
	return inside_view_distance if inside_view_distance >= 0.0 else _inside_auto


## Auto reach, settled once furnished: shops and hand-built shells always draw.
func _settle_inside_auto() -> void:
	var shop := layout == null or shop_business() != &""
	for path: NodePath in furnishing_paths:
		var root := get_node_or_null(path)
		if not shop and root != null and not root.find_children("*", "StoreShelf", true, false).is_empty():
			shop = true
	_inside_auto = 0.0 if shop else INSIDE_VIEW_AUTO


## Server: keep the interior awake ([param on]) or let it sleep again once
## every holder let go. Wakes it at once.
func hold_awake(on: bool) -> void:
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		return
	_held_awake = maxi(_held_awake + (1 if on else -1), 0)
	if _held_awake > 0 and not _active:
		set_interior_active(true)


## The server also wakes interiors around remote players, so their furniture
## and doors answer them. On a client the camera's reach follows the View
## distance setting; the host keeps [member activation_distance], so what it
## simulates never depends on its own settings. Every peer also counts its own
## body: the floor under the player never sleeps because the camera is
## elsewhere (the map's overhead camera, a cinematic, a recap stage).
func _update_activation() -> void:
	if not is_inside_tree():
		return
	var server := multiplayer.has_multiplayer_peer() and multiplayer.is_server()
	var gap := activation_gap(server)
	if gap == INF:
		return
	var margin := activation_margin if _active else 0.0
	var on := gap <= activation_distance + margin or _held_awake > 0
	if on != _active:
		set_interior_active(on)
	var shown := true
	var inside := inside_reach()
	var camera := get_viewport().get_camera_3d()
	if camera != null and inside > 0.0:
		var slack := INSIDE_VIEW_MARGIN if _contents_drawn else 0.0
		shown = _gap_to(camera.global_position) <= inside * PropCuller.view_scale() + slack
	if shown != _contents_drawn:
		_show_contents(shown)
	else:
		_update_loose()


## How far the nearest thing that keeps this interior awake is from the
## hollow, in [member activation_distance] terms (INF: nothing to measure
## yet). [param server]: every player's body counts; otherwise only this
## peer's. The camera counts too, its reach scaled by the View distance on a
## client.
func activation_gap(server: bool) -> float:
	var gap := INF
	var camera := get_viewport().get_camera_3d()
	if camera != null:
		var reach := activation_distance if server else activation_distance * PropCuller.view_scale()
		# Shifted so one limit covers the camera's reach and the players'.
		gap = _gap_to(camera.global_position) - reach + activation_distance
	if server:
		for node: Node in get_tree().get_nodes_in_group(&"player"):
			gap = minf(gap, _gap_to((node as Node3D).global_position))
	else:
		var me := PlayerViews.local_player(get_tree())
		if me != null and me.is_inside_tree():
			gap = minf(gap, _gap_to(me.global_position))
	return gap


## Wakes or sleeps this interior now by [method activation_gap] (not on the
## shared ticker's next pass).
func refresh_activation() -> void:
	_update_activation()


## Distance from [param world] to the hollow (0 inside).
func _gap_to(world: Vector3) -> float:
	var eye := to_local(world)
	return eye.distance_to(eye.clamp(interior_min, interior_max))


func storey_count() -> int:
	return layout.floors.size() if layout != null else 0


## Height of a storey's floor in local space.
func storey_floor_y(storey: int) -> float:
	var levels := maxi(storey_count(), 1)
	return interior_min.y + (interior_max.y - interior_min.y) * storey / levels


func apartment_count() -> int:
	return (_data.get("apartments", []) as Array).size()


## Index of the flat [param world] stands in, or -1 (halls, lobby, outside).
func apartment_at(world: Vector3) -> int:
	if _data.is_empty():
		return -1
	var k: Transform3D = _data["k"]
	var kit := k.affine_inverse() * (global_transform.affine_inverse() * world)
	var key := Vector3i(floori(kit.x / CELL), floori(kit.z / CELL), floori((kit.y + 1.0) / CELL))
	return int((_data["cell_apt"] as Dictionary).get(key, -1))


func apartment_contains(index: int, world: Vector3) -> bool:
	return index >= 0 and apartment_at(world) == index


## Cell centres of a flat on its floor, world space.
func apartment_points(index: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	if index < 0 or index >= apartment_count():
		return out
	var apt: Dictionary = _data["apartments"][index]
	for cell: Vector2i in apt["cells"]:
		out.append(_cell_world(cell, int(apt["storey"])))
	return out


## Entry doors of a flat (usually one).
func apartment_doors(index: int) -> Array[Node3D]:
	var out: Array[Node3D] = []
	if index < 0 or index >= apartment_count():
		return out
	for d: int in _data["apartments"][index]["doors"]:
		if d < _door_nodes.size() and is_instance_valid(_door_nodes[d]):
			out.append(_door_nodes[d])
	return out


## The flat's cell on the inside of [param door], world space.
func apartment_door_inside(index: int, door: Node3D) -> Vector3:
	var at := door.global_position
	if index < 0 or index >= apartment_count():
		return at
	var apt: Dictionary = _data["apartments"][index]
	for d: int in apt["doors"]:
		if d < _door_nodes.size() and _door_nodes[d] == door:
			for cell: Vector2i in _data["doors"][d]["cells"]:
				if (apt["cells"] as Array).has(cell):
					return _cell_world(cell, int(apt["storey"]))
	return at


## The room side of [param door], one of this building's generated doors,
## world space: a flat's cell for its entry door ([method apartment_door_inside]),
## else the cell that is a room, not a hall ([constant HALLS]) or the street,
## like a ground-floor flat off the lobby. INF for a shell door, a door
## between two rooms or two halls, and doors this building did not hang.
## [method SwingDoor.room_spot] uses it for the thumb-turn.
func door_room_point(door: Node3D) -> Vector3:
	var d := _door_nodes.find(door)
	if d < 0 or not _data.has("doors") or d >= (_data["doors"] as Array).size():
		return Vector3.INF
	for apt in apartment_count():
		if (_data["apartments"][apt]["doors"] as Array).has(d):
			return apartment_door_inside(apt, door)
	var entry: Dictionary = _data["doors"][d]
	if entry.get("shell", false) or not entry.has("rooms"):
		return Vector3.INF
	var rooms: Array = entry["rooms"]
	var cells: Array = entry["cells"]
	var hall_a := HALLS.has(String(rooms[0]).to_lower())
	var hall_b := HALLS.has(String(rooms[1]).to_lower())
	if hall_a == hall_b:
		return Vector3.INF
	return _cell_world(cells[1] if hall_a else cells[0], int(entry["storey"]))


## Beds of a flat: "pose" (SleepSocket on the mattress, head toward -Z)
## and "sides" (floor points to get in and out from), world space.
func apartment_beds(index: int) -> Array:
	return _apt_world(index, "beds")


## Seats of a flat: "pose" (seat surface, facing -Z) and "sides" (where to
## stand up to), world space.
func apartment_seats(index: int) -> Array:
	return _apt_world(index, "seats")


func _apt_world(index: int, key: String) -> Array:
	var out: Array = []
	if index < 0 or index >= _apt_props.size():
		return out
	var xf := global_transform
	for entry: Dictionary in _apt_props[index][key]:
		var sides := PackedVector3Array()
		for p: Vector3 in entry.get("sides", PackedVector3Array()):
			sides.append(xf * p)
		var pose: Transform3D = xf * (entry["pose"] as Transform3D)
		pose.basis = pose.basis.orthonormalized()
		out.append({"pose": pose, "sides": sides})
	return out


## Where to start up (or down) the stairs, world space, on the floor you
## stand on: the foot of each flight when [param up], else its head on the
## floor above. Layout flights ([member InteriorLayout.stairs]) plus
## hand-built ones (a node named `Stair` / `Stairs` / `Stair2`). Mission pins lead here first when the target is on another
## storey ([EntranceRouter]).
func stair_points(up: bool) -> PackedVector3Array:
	var out := PackedVector3Array()
	if layout != null and _data.has("k"):
		var k: Transform3D = _data["k"]
		for stair: InteriorStair in layout.stairs:
			if stair == null or stair.storey < 0 or stair.storey + 1 >= storey_count():
				continue
			var g := _flight(stair)
			var at: Vector3 = g["bottom"] if up else (g["top"] as Vector3) + Vector3(0.0, CELL, 0.0)
			out.append(global_transform * (k * at))
	for flight: Dictionary in _hand_stairs:
		out.append(flight["foot"] if up else flight["head"])
	return out


## The floor plan's ground-floor ways in, world space on the outer wall line
## at floor height: its doors, arches and openings, else the middle of each
## open stretch (the shell has the door somewhere along it). Empty without a
## layout. [EntranceRouter] leads mission pins here when no door is hung.
func layout_ways_in() -> PackedVector3Array:
	var out := PackedVector3Array()
	if not _data.has("k"):
		return out
	var k: Transform3D = _data["k"]
	var best := -1
	for way: Array in _data.get("ways_in", []):
		if best >= 0 and int(way[3]) > best:
			break
		best = int(way[3])
		out.append(global_transform * (k * (way[0] as Vector3)))
	return out


## Hand-built flights ([method stair_points]), outside the generated
## storeys: the box of each one's meshes, its low end (where the highest
## vertex near that end is lower) the foot on the floor, the other end the
## head, a guard rail's height (1 m) under the top of the meshes there.
func _capture_hand_stairs() -> void:
	_hand_stairs.clear()
	var named := RegEx.create_from_string("(?i)^stairs?[0-9]*$")
	for node: Node in find_children("Stair*", "Node3D", true, false):
		if not named.search(String(node.name)) or (_generated != null and _generated.is_ancestor_of(node)):
			continue
		var box := WorldWaypointLayer.visual_box(node as Node3D)
		if box.size == Vector3.ZERO:
			continue
		var axis := Vector3.RIGHT if box.size.x >= box.size.z else Vector3.BACK
		var start := box.position.dot(axis)
		var span := maxf(box.size.dot(axis), 0.01)
		var tops := [-INF, -INF]
		var meshes: Array[Node] = node.find_children("*", "MeshInstance3D", true, false)
		meshes.append(node)
		for item: Node in meshes:
			var mesh := item as MeshInstance3D
			if mesh == null or mesh.mesh == null:
				continue
			var xf := mesh.global_transform
			for v: Vector3 in mesh.mesh.get_faces():
				var w := xf * v
				var t := (w.dot(axis) - start) / span
				if t <= 0.25:
					tops[0] = maxf(tops[0], w.y)
				elif t >= 0.75:
					tops[1] = maxf(tops[1], w.y)
		var low := 0 if tops[0] <= tops[1] else 1
		var mid := box.get_center()
		var foot := mid + axis * (span * (0.45 if low == 1 else -0.45))
		var head := mid + axis * (span * (0.45 if low == 0 else -0.45))
		foot.y = box.position.y
		head.y = (tops[1 - low] if tops[1 - low] > -INF else box.end.y) - 1.0
		_hand_stairs.append({"foot": foot, "head": head})


## Ground-floor cell centres (common lobby), world space.
func lobby_points() -> PackedVector3Array:
	var out := PackedVector3Array()
	for cell: Vector2i in _data.get("lobby", []):
		out.append(_cell_world(cell, 0))
	return out


func _cell_world(cell: Vector2i, f: int) -> Vector3:
	var k: Transform3D = _data["k"]
	return global_transform * (k * Vector3(CELL * cell.x + CELL * 0.5, CELL * f, CELL * cell.y + CELL * 0.5))


## Distance from the nearest player's cull point ([method PlayerViews.points]:
## the opening cinematic's camera stands in for the local player) to the
## hollow, in this node's units. The residents stream on it; the floors' own
## wake ([method _update_activation]) keeps every real body.
func player_gap() -> float:
	var gap := INF
	if not is_inside_tree():
		return gap
	for at: Vector3 in PlayerViews.points(get_tree()):
		var eye := to_local(at)
		gap = minf(gap, eye.distance_to(eye.clamp(interior_min, interior_max)))
	return gap


func rebuild() -> void:
	_queued = false
	for node in [_generated, _exterior]:
		if node != null:
			node.free()
	_generated = null
	_exterior = null
	_bind()
	if layout == null or layout.floors.is_empty():
		return
	var data := _build_data()
	_data = data
	_generated = Node3D.new()
	_generated.name = "Generated"
	_set_awake(_generated, _active)
	add_child(_generated)
	_exterior = Node3D.new()
	_exterior.name = "GeneratedExterior"
	add_child(_exterior)
	_spawn(data)


func _rebuild_fresh() -> void:
	InteriorKit.clear_cache()
	_cache.clear()
	_scaled.clear()
	rebuild()


func _queue_rebuild() -> void:
	if _queued or not is_inside_tree():
		return
	_queued = true
	rebuild.call_deferred()


func _bind() -> void:
	if not Engine.is_editor_hint():
		return
	for res: Resource in _bound:
		if is_instance_valid(res) and res.changed.is_connected(_queue_rebuild):
			res.changed.disconnect(_queue_rebuild)
	_bound.clear()
	if layout == null:
		return
	var all: Array[Resource] = [layout]
	for plan: InteriorFloorPlan in layout.floors:
		if plan != null:
			all.append(plan)
	for stair: InteriorStair in layout.stairs:
		if stair != null:
			all.append(stair)
	for res: Resource in all:
		if not res.changed.is_connected(_queue_rebuild):
			res.changed.connect(_queue_rebuild)
		_bound.append(res)


# --- data ------------------------------------------------------------------


func _build_data() -> Dictionary:
	if Engine.is_editor_hint():
		return _compute()
	var key := str([layout.get_instance_id(), interior_min, interior_max, shell_openings,
		shell_doors, window_piece, doorway_piece, fixture_piece, ceiling_lights, light_range,
		finish_tint, light_switches])
	if not _cache.has(key):
		_cache[key] = _compute()
	return _cache[key]


func _compute() -> Dictionary:
	_cols = layout.columns
	_rows = layout.rows
	_levels = layout.floors.size()
	var span := interior_max - interior_min
	_k = Transform3D(Basis.from_scale(Vector3(span.x / (CELL * _cols),
		span.y / (CELL * _levels), span.z / (CELL * _rows))), interior_min)
	_shell_done.clear()
	_parse()
	_cut_holes()
	var data := {"storeys": [], "lights": [], "doors": [], "switches": []}
	for f in _levels:
		var batch := InteriorKit.Batch.new()
		var plan_f := layout.floors[f]
		batch.tint = finish_tint * plan_f.tint if plan_f != null else finish_tint
		var shapes: Array = []
		_build_cells(f, batch, data)
		_build_edges(f, batch, data)
		if light_switches:
			_plan_switches(f, data)
		_build_posts(f, batch)
		_build_stairs(f, batch, shapes)
		_build_hole_edges(f, batch, shapes)
		_build_void_edges(f, batch, shapes)
		var soup: ConcavePolygonShape3D = null
		if not batch.faces.is_empty():
			soup = ConcavePolygonShape3D.new()
			soup.backface_collision = true
			soup.set_faces(batch.faces)
		data["storeys"].append({
			"mesh": null if batch.is_empty() else batch.commit(),
			"skin": batch.commit_skin(),
			"soup": soup,
			"shapes": shapes,
		})
	_find_apartments(data)
	data["ways_in"] = _ways_in()
	# Room letters per storey, for wall paint ([method paint_room_at]): a
	# cached copy skips [method _parse], so [member _rooms] may be empty.
	data["rooms"] = _rooms.duplicate()
	return data


func _parse() -> void:
	_rooms.clear()
	_h.clear()
	_v.clear()
	_holes.clear()
	_flights.clear()
	for f in _levels:
		var plan := layout.floors[f]
		var lines := _plan_lines(plan.map if plan != null else "")
		var rooms := PackedStringArray()
		rooms.resize(_cols * _rows)
		var h := PackedStringArray()
		h.resize(_cols * (_rows + 1))
		var v := PackedStringArray()
		v.resize((_cols + 1) * _rows)
		for r in _rows + 1:
			for c in _cols + 1:
				if c < _cols:
					h[c + r * _cols] = _at(lines, 2 * r, 2 * c + 1)
				if r < _rows:
					v[c + r * (_cols + 1)] = _at(lines, 2 * r + 1, 2 * c)
					if c < _cols:
						rooms[c + r * _cols] = _at(lines, 2 * r + 1, 2 * c + 1)
		var holes := PackedByteArray()
		holes.resize(_cols * _rows * 4)
		holes.fill(0)
		_rooms.append(rooms)
		_h.append(h)
		_v.append(v)
		_holes.append(holes)
		_flights.append([])


func _plan_lines(map: String) -> PackedStringArray:
	var lines := map.replace("\r", "").split("\n")
	while lines.size() > 2 * _rows + 1 and lines[0].strip_edges() == "":
		lines.remove_at(0)
	return lines


func _at(lines: PackedStringArray, line: int, column: int) -> String:
	if line >= lines.size() or column >= lines[line].length():
		return " "
	return lines[line][column]


func _cut_holes() -> void:
	for stair: InteriorStair in layout.stairs:
		if not _valid_stair(stair):
			continue
		var rect: Rect2 = _flight(stair)["rect"]
		_flights[stair.storey].append(rect)
		var holes := _holes[stair.storey + 1]
		for r in _rows:
			for c in _cols:
				for q in 4:
					var p := Vector2(CELL * c + 1.0 + 2.0 * (q % 2), CELL * r + 1.0 + 2.0 * (q >> 1))
					if rect.has_point(p):
						holes[(c + r * _cols) * 4 + q] = 1
		_holes[stair.storey + 1] = holes
	for f in range(1, _levels):
		var plan := layout.floors[f]
		if plan == null or plan.voids.is_empty():
			continue
		var open := _holes[f]
		for cell: Vector2i in plan.voids:
			if cell.x < 0 or cell.y < 0 or cell.x >= _cols or cell.y >= _rows:
				continue
			for q in 4:
				open[(cell.x + cell.y * _cols) * 4 + q] = 1
		_holes[f] = open


func _valid_stair(stair: InteriorStair) -> bool:
	return stair != null and stair.storey >= 0 and stair.storey + 1 < _levels


func _flight(stair: InteriorStair) -> Dictionary:
	var dir := SIDE_DIR[stair.direction]
	var across := Vector3.RIGHT if is_zero_approx(dir.x) else Vector3.BACK
	var width := CELL if stair.lane == InteriorStair.Lane.FULL else CELL * 0.5
	var shift := 0.0
	if stair.lane == InteriorStair.Lane.LOW:
		shift = -1.0
	elif stair.lane == InteriorStair.Lane.HIGH:
		shift = 1.0
	var bottom := _cell_center(stair.storey, stair.start_cell.x, stair.start_cell.y) \
		- dir * (CELL * 0.5) + across * shift
	var top := bottom + dir * (CELL * stair.length_cells)
	var a := bottom - across * (width * 0.5)
	var b := top + across * (width * 0.5)
	return {
		"dir": dir, "across": across, "width": width, "bottom": bottom, "top": top,
		"rect": Rect2(Vector2(a.x, a.z), Vector2.ZERO).expand(Vector2(b.x, b.z)),
	}


func _cell_center(f: int, c: int, r: int) -> Vector3:
	return Vector3(CELL * c + CELL * 0.5, CELL * f, CELL * r + CELL * 0.5)


func _room(f: int, c: int, r: int) -> String:
	if f < 0 or f >= _levels or c < 0 or r < 0 or c >= _cols or r >= _rows:
		return ""
	var ch := _rooms[f][c + r * _cols]
	return ch if ch.to_upper() != ch.to_lower() else ""


func _room_at(f: int, p: Vector3) -> String:
	return _room(f, floori(p.x / CELL), floori(p.z / CELL))


## Edge on row line [param line] (0 = back wall) above column [param c].
func _hkind(f: int, c: int, line: int) -> Edge:
	if c < 0 or c >= _cols or line < 0 or line > _rows:
		return Edge.NONE
	return _edge_kind(_h[f][c + line * _cols], _room(f, c, line - 1), _room(f, c, line))


## Edge on column line [param line] (0 = west wall) beside row [param r].
func _vkind(f: int, line: int, r: int) -> Edge:
	if r < 0 or r >= _rows or line < 0 or line > _cols:
		return Edge.NONE
	return _edge_kind(_v[f][line + r * (_cols + 1)], _room(f, line - 1, r), _room(f, line, r))


func _edge_kind(code: String, a: String, b: String) -> Edge:
	if a == "" and b == "":
		return Edge.NONE
	match code:
		" ":
			return Edge.WALL if a != b else Edge.NONE
		".":
			return Edge.NONE
		"D":
			return Edge.DOOR
		"P":
			return Edge.ENTRY
		"d":
			return Edge.DOORWAY
		"A":
			return Edge.ARCH
		"W":
			return Edge.WINDOW
		"C":
			return Edge.CURTAIN
		"E":
			return Edge.SHELL if a == "" or b == "" else Edge.WALL
		"V":
			return Edge.VAULT
	return Edge.WALL


func _quadrants(f: int, c: int, r: int) -> Array[bool]:
	var out: Array[bool] = [true, true, true, true]
	if f < 0 or f >= _levels:
		return out
	for q in 4:
		out[q] = _holes[f][(c + r * _cols) * 4 + q] == 0
	return out


func _put(batch: InteriorKit.Batch, piece: String, kit_xform: Transform3D,
		collide: bool = true) -> void:
	batch.add_piece(piece, _k * kit_xform, collide)


func _is_frame(part: Dictionary, piece: String) -> bool:
	return String(part["name"]).to_lower() == piece.get_file().to_lower()


func _side_basis(side: int) -> Basis:
	return Basis(Vector3.UP, SIDE_YAW[side])


func _yaw_toward(dir: Vector3) -> float:
	for side in 4:
		if SIDE_DIR[side].dot(dir) > 0.5:
			return SIDE_YAW[side]
	return 0.0


# --- apartments --------------------------------------------------------------


## Flats: rooms joined by doors and doorways but not by an entry ('P') door,
## off the stair halls. Stored in [param data] so every copy of the layout
## shares them: "apartments" (storey, cells, entry door indices), "cell_apt"
## (Vector3i(c, r, f) -> index), and the grid ("k", "cols", "rows", "levels").
func _find_apartments(data: Dictionary) -> void:
	var apartments: Array = []
	var cell_apt := {}
	var lobby: Array[Vector2i] = []
	for f in _levels:
		var zone := PackedInt32Array()
		zone.resize(_cols * _rows)
		zone.fill(-1)
		for start in _cols * _rows:
			if zone[start] != -1 or _room(f, start % _cols, start / _cols) == "":
				continue
			var cells: Array[Vector2i] = []
			var stack: Array[int] = [start]
			zone[start] = start
			var common := f == 0
			while not stack.is_empty():
				var i: int = stack.pop_back()
				var cell := Vector2i(i % _cols, i / _cols)
				cells.append(cell)
				if _stair_cell(f, cell.x, cell.y):
					common = true
				for step: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var n := cell + step
					if n.x < 0 or n.y < 0 or n.x >= _cols or n.y >= _rows or _room(f, n.x, n.y) == "":
						continue
					var j := n.x + n.y * _cols
					if zone[j] != -1 or not _inner_passage(f, cell, n):
						continue
					zone[j] = start
					stack.append(j)
			if f == 0:
				lobby.append_array(cells)
			if common:
				continue
			var doors: Array[int] = []
			for d in data["doors"].size():
				var entry: Dictionary = data["doors"][d]
				if not entry.get("entry", false) or int(entry["storey"]) != f:
					continue
				for cell: Vector2i in entry["cells"]:
					if cells.has(cell):
						doors.append(d)
						break
			if doors.is_empty():
				continue
			for cell: Vector2i in cells:
				cell_apt[Vector3i(cell.x, cell.y, f)] = apartments.size()
			apartments.append({"storey": f, "cells": cells, "doors": doors})
	data["apartments"] = apartments
	data["cell_apt"] = cell_apt
	data["lobby"] = lobby
	data["k"] = _k
	data["cols"] = _cols
	data["rows"] = _rows
	data["levels"] = _levels


## A flight starts here or lands here.
func _stair_cell(f: int, c: int, r: int) -> bool:
	if _quadrants(f, c, r).has(false):
		return true
	var cell := Rect2(CELL * c, CELL * r, CELL, CELL).grow(-0.2)
	for rect: Rect2 in _flights[f]:
		if rect.intersects(cell):
			return true
	return false


## Walkable edge inside one flat (no wall, no entry door).
func _inner_passage(f: int, a: Vector2i, b: Vector2i) -> bool:
	var kind: Edge
	if a.y == b.y:
		kind = _vkind(f, maxi(a.x, b.x), a.y)
	else:
		kind = _hkind(f, a.x, maxi(a.y, b.y))
	return kind == Edge.NONE or kind == Edge.DOOR or kind == Edge.DOORWAY or kind == Edge.ARCH


# --- cells -------------------------------------------------------------------


func _build_cells(f: int, batch: InteriorKit.Batch, data: Dictionary) -> void:
	var cell := _k.basis.get_scale() * CELL
	var plan := layout.floors[f]
	var unlit := plan.unlit if plan != null else ""
	var every := maxi(layout.light_every, 1)
	var ids := _room_ids(f)
	var lit_cells := {}
	for r in _rows:
		for c in _cols:
			var room := _room(f, c, r)
			if room == "":
				continue
			var style := layout.style_for(room)
			var center := _cell_center(f, c, r)
			_cover(batch, center, _quadrants(f, c, r), "floor" + style[0], "floorHalf" + style[0], true)
			var above := _quadrants(f + 1, c, r)
			_cover(batch, center, above, "ceiling" + style[2], "ceilingHalf" + style[2], false)
			if not ceiling_lights or above.count(true) < 2:
				continue
			var id := ids[c + r * _cols]
			var nth: int = lit_cells.get(id, 0)
			lit_cells[id] = nth + 1
			if nth % every != 0:
				continue
			var spot := center
			if above.has(false):
				var offset := Vector3.ZERO
				for q in 4:
					if above[q]:
						offset += Vector3(-1.0 + 2.0 * (q % 2), 0.0, -1.0 + 2.0 * (q >> 1))
				spot += offset / above.count(true)
			var fixture := plan.fixture_piece if plan != null and plan.fixture_piece != "" else fixture_piece
			_put(batch, fixture, Transform3D(Basis.IDENTITY, spot + Vector3(0, 3.95, 0)), false)
			if unlit.contains(room):
				continue
			var lamp := {
				"position": _k * (spot + Vector3(0, 3.1, 0)),
				"range": light_range * maxf(cell.x, cell.z),
				"storey": f,
				"room": id,
			}
			if plan != null and plan.light_color.a > 0.0:
				lamp["color"] = plan.light_color
			data["lights"].append(lamp)


## Connected room per cell on storey [param f]; -1 where there is no room.
func _room_ids(f: int) -> PackedInt32Array:
	var ids := PackedInt32Array()
	ids.resize(_cols * _rows)
	ids.fill(-1)
	var next := 0
	for start in _cols * _rows:
		var room := _room(f, start % _cols, start / _cols)
		if room == "" or ids[start] != -1:
			continue
		var stack: Array[int] = [start]
		ids[start] = next
		while not stack.is_empty():
			var i: int = stack.pop_back()
			var c := i % _cols
			var r := i / _cols
			for step: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var nc := c + step.x
				var nr := r + step.y
				if nc < 0 or nr < 0 or nc >= _cols or nr >= _rows:
					continue
				var j := nc + nr * _cols
				if ids[j] == -1 and _room(f, nc, nr) == room:
					ids[j] = next
					stack.append(j)
		next += 1
	return ids


## One wall switch per lit room on storey [param f]: beside its entry door,
## else an inner door or doorway, else a plain wall. Stored local space in
## data["switches"] as "xform" (+Z out of the wall), "storey", "room".
func _plan_switches(f: int, data: Dictionary) -> void:
	var lit := {}
	for entry: Dictionary in data["lights"]:
		if int(entry["storey"]) == f:
			lit[int(entry["room"])] = true
	if lit.is_empty():
		return
	var ids := _room_ids(f)
	var best := {}
	for r in _rows:
		for c in _cols:
			var id := ids[c + r * _cols]
			if not lit.has(id):
				continue
			for side in 4:
				var score := _switch_score(f, c, r, side)
				if score > 0 and (not best.has(id) or score > int(best[id][0])):
					best[id] = [score, c, r, side]
	var hole := _door_hole()
	var lift := 1.3 / _k.basis.get_scale().y
	for id: int in best:
		var pick: Array = best[id]
		var side: int = pick[3]
		var u := 0.0
		if int(pick[0]) > 1:
			u = (hole.y + 0.22) * (-1.0 if hole.x > 0.0 else 1.0) + hole.x
		var kit := _cell_center(f, pick[1], pick[2]) \
			+ _side_basis(side) * Vector3(u, lift, CELL * 0.5 - 0.1 - 0.012)
		data["switches"].append({
			"xform": Transform3D(Basis(Vector3.UP, SIDE_YAW[side] + PI), _k * kit),
			"storey": f,
			"room": id,
		})


func _switch_score(f: int, c: int, r: int, side: int) -> int:
	var kind: Edge
	match side:
		0: kind = _hkind(f, c, r)
		1: kind = _vkind(f, c + 1, r)
		2: kind = _hkind(f, c, r + 1)
		_: kind = _vkind(f, c, r)
	match kind:
		Edge.ENTRY:
			return 4
		Edge.DOOR:
			return 3
		Edge.DOORWAY:
			return 2
		Edge.WALL:
			return 1
	return 0


## Door hole of the wall piece: centre and half width along the wall.
func _door_hole() -> Vector2:
	for part: Dictionary in InteriorKit.parts(doorway_piece):
		if _is_frame(part, doorway_piece):
			var box := (part["xform"] as Transform3D) * (part["mesh"] as Mesh).get_aabb()
			return Vector2(box.get_center().x, box.size.x * 0.5)
	return Vector2(0.0, 0.92)


## Full piece when the whole cell is present, otherwise halves and quarters.
func _cover(batch: InteriorKit.Batch, center: Vector3, present: Array[bool],
		full: String, half: String, collide: bool) -> void:
	if not present.has(false):
		_put(batch, full, Transform3D(Basis.IDENTITY, center), collide)
		return
	var left := present.duplicate()
	for h: Array in HALVES:
		if left[h[0]] and left[h[1]]:
			_put(batch, half, Transform3D(Basis(Vector3.UP, h[2]), center), collide)
			left[h[0]] = false
			left[h[1]] = false
	for q in 4:
		if left[q]:
			var offset := Vector3(-1.0 + 2.0 * (q % 2), 0.0, -1.0 + 2.0 * (q >> 1))
			_put(batch, full, Transform3D(Basis.from_scale(Vector3(0.5, 1.0, 0.5)), center + offset), collide)


# --- edges -------------------------------------------------------------------


func _build_edges(f: int, batch: InteriorKit.Batch, data: Dictionary) -> void:
	for line in _rows + 1:
		for c in _cols:
			var kind := _hkind(f, c, line)
			if kind == Edge.NONE:
				continue
			var north := _room(f, c, line - 1)
			var south := _room(f, c, line)
			if north != "":
				_side(f, batch, data, c, line - 1, 2, north, kind, south == "", true)
			if south != "":
				_side(f, batch, data, c, line, 0, south, kind, north == "", north == "")
	for r in _rows:
		for line in _cols + 1:
			var kind := _vkind(f, line, r)
			if kind == Edge.NONE:
				continue
			var west := _room(f, line - 1, r)
			var east := _room(f, line, r)
			if west != "":
				_side(f, batch, data, line - 1, r, 1, west, kind, east == "", true)
			if east != "":
				_side(f, batch, data, line, r, 3, east, kind, west == "", west == "")


## One room's face of an edge. [param primary] is set for exactly one side, so
## doors and frames are not doubled.
func _side(f: int, batch: InteriorKit.Batch, data: Dictionary, c: int, r: int, side: int,
		room: String, kind: Edge, outer: bool, primary: bool) -> void:
	var wall := layout.style_for(room)[1]
	var xf := Transform3D(_side_basis(side), _cell_center(f, c, r))
	# The building's outer edge can show from the street where the shell is
	# open (recessed entrances, shop fronts): it gets an outside skin.
	if outer or kind == Edge.SHELL:
		batch.skin_out = (_k.basis * SIDE_DIR[side]).normalized()
	_side_kind(f, batch, data, c, r, side, room, kind, outer, primary, wall, xf)
	batch.skin_out = Vector3.ZERO


func _side_kind(f: int, batch: InteriorKit.Batch, data: Dictionary, c: int, r: int, side: int,
		room: String, kind: Edge, outer: bool, primary: bool, wall: String, xf: Transform3D) -> void:
	match kind:
		Edge.WALL:
			_put(batch, "wall" + wall, xf)
		Edge.DOOR, Edge.ENTRY, Edge.DOORWAY:
			_put(batch, "wallDoor" + wall, xf)
			if not primary:
				return
			if kind == Edge.DOORWAY:
				_put_frame(batch, doorway_piece, xf)
			else:
				var s := _k.basis.get_scale()
				var step := SIDE_DIR[side]
				data["doors"].append({
					"entry": kind == Edge.ENTRY,
					"outer": outer,
					"xform": Transform3D(xf.basis, _k * xf.origin),
					"scale": Vector3(s.z, s.y, s.x) if side % 2 == 1 else s,
					"storey": f,
					"cells": [Vector2i(c, r), Vector2i(c + roundi(step.x), r + roundi(step.z))],
					"rooms": [room, _room(f, c + roundi(step.x), r + roundi(step.z))],
				})
		Edge.ARCH:
			_put(batch, "arch" + wall, xf)
		Edge.WINDOW, Edge.CURTAIN:
			_put(batch, "wallWindow" + wall, xf)
			_put_window(batch, xf, outer)
			if kind == Edge.CURTAIN:
				batch.skin_out = Vector3.ZERO
				_put(batch, CURTAINS[room.to_lower().unicode_at(0) % CURTAINS.size()], xf, false)
		Edge.SHELL:
			_shell_side(f, batch, data, c, r, side, wall, xf)
		Edge.VAULT:
			# The wall round a square hole for a hand-hung vault door.
			var s := _k.basis.get_scale()
			var along := s.z if side % 2 == 1 else s.x
			var half := minf(layout.vault_opening.x * 0.5 / along, CELL * 0.5 - 0.05)
			var top := minf(layout.vault_opening.y / s.y, CELL)
			_strip(batch, wall, xf, -CELL * 0.5, -half, 0.0, CELL)
			_strip(batch, wall, xf, half, CELL * 0.5, 0.0, CELL)
			if top < CELL - 0.01:
				_strip(batch, wall, xf, -half, half, top, CELL)


func _put_frame(batch: InteriorKit.Batch, piece: String, xf: Transform3D) -> void:
	for part: Dictionary in InteriorKit.parts(piece):
		if _is_frame(part, piece):
			batch.add_mesh(part["mesh"], _k * xf * (part["xform"] as Transform3D), false)


## Glass only shows on the outside of the building; inside it is an open hatch
## you still cannot climb through.
func _put_window(batch: InteriorKit.Batch, xf: Transform3D, outer: bool) -> void:
	for part: Dictionary in InteriorKit.parts(window_piece):
		var part_xf := _k * xf * (part["xform"] as Transform3D)
		if outer or _is_frame(part, window_piece):
			batch.add_mesh(part["mesh"], part_xf, true)
		else:
			batch.add_collision(part["mesh"], part_xf)


func _shell_side(f: int, batch: InteriorKit.Batch, data: Dictionary, c: int, r: int,
		side: int, wall: String, xf: Transform3D) -> void:
	var gaps := _shell_gaps(f, c, r, side, data)
	if gaps.is_empty():
		_put(batch, "wall" + wall, xf)
		return
	var u := -CELL * 0.5
	for gap: Vector4 in gaps:
		if gap.x > u + 0.01:
			_strip(batch, wall, xf, u, gap.x, 0.0, CELL)
		if gap.w < CELL - 0.01:
			_strip(batch, wall, xf, gap.x, gap.y, gap.w, CELL)
		if gap.z > 0.01:
			_strip(batch, wall, xf, gap.x, gap.y, 0.0, gap.z)
		u = maxf(u, gap.y)
	if u < CELL * 0.5 - 0.01:
		_strip(batch, wall, xf, u, CELL * 0.5, 0.0, CELL)


## Shell openings crossing this side, as (u0, u1, v0, v1) on the wall panel:
## u runs along the panel (-2..2), v up from the floor (0..4).
func _shell_gaps(f: int, c: int, r: int, side: int, data: Dictionary) -> Array[Vector4]:
	var out: Array[Vector4] = []
	var to_kit := _k.affine_inverse()
	var center := _cell_center(f, c, r)
	var dir := SIDE_DIR[side]
	var edge := center + dir * (CELL * 0.5)
	var u_axis := _side_basis(side) * Vector3.RIGHT
	var along_x := absf(dir.x) > 0.5
	for i in shell_openings.size():
		var box := shell_openings[i]
		var a := to_kit * box.position
		var b := to_kit * box.end
		var lo := a.min(b)
		var hi := a.max(b)
		var edge_n := edge.x if along_x else edge.z
		var lo_n := lo.x if along_x else lo.z
		var hi_n := hi.x if along_x else hi.z
		if edge_n < lo_n - 0.6 or edge_n > hi_n + 0.6:
			continue
		var p0 := (lo - center).dot(u_axis)
		var p1 := (hi - center).dot(u_axis)
		var u0 := maxf(minf(p0, p1), -CELL * 0.5)
		var u1 := minf(maxf(p0, p1), CELL * 0.5)
		var v0 := clampf(lo.y - center.y, 0.0, CELL)
		var v1 := clampf(hi.y - center.y, 0.0, CELL)
		if u1 - u0 < 0.01 or v1 - v0 < 0.01:
			continue
		out.append(Vector4(u0, u1, v0, v1))
		if shell_doors and v0 < 0.05 and v1 < CELL - 0.05 and not _shell_done.has(i):
			_shell_done[i] = true
			_shell_door(box, side, f, data)
	out.sort_custom(func(p: Vector4, q: Vector4) -> bool: return p.x < q.x)
	return out


func _shell_door(box: AABB, side: int, f: int, data: Dictionary) -> void:
	var frame := AABB()
	for part: Dictionary in InteriorKit.parts(doorway_piece):
		if _is_frame(part, doorway_piece):
			frame = (part["xform"] as Transform3D) * (part["mesh"] as Mesh).get_aabb()
	if frame.size.x <= 0.0:
		return
	var rot := _side_basis(side)
	var width := absf(box.size.dot(rot * Vector3.RIGHT))
	var s := Vector3(width / frame.size.x, box.size.y / frame.size.y, 1.0)
	var bottom := Vector3(box.get_center().x, box.position.y, box.get_center().z)
	var origin := bottom - rot * Vector3(frame.get_center().x * s.x, 0.0, frame.get_center().z)
	data["doors"].append({"shell": true, "xform": Transform3D(rot, origin), "scale": s, "storey": f})


## A stretched wall panel covering u0..u1, v0..v1 of the side.
func _strip(batch: InteriorKit.Batch, wall: String, xf: Transform3D,
		u0: float, u1: float, v0: float, v1: float) -> void:
	var piece := "wall" + wall
	var src_width := CELL
	var src_min := -CELL * 0.5
	if u1 - u0 <= CELL * 0.5 and InteriorKit.has_piece("wallHalf" + wall):
		piece = "wallHalf" + wall
		src_width = CELL * 0.5
	var su := (u1 - u0) / src_width
	var local := Transform3D(Basis.from_scale(Vector3(su, (v1 - v0) / CELL, 1.0)),
		Vector3(u0 - src_min * su, v0, 0.0))
	_put(batch, piece, xf * local)


## Fillers at wall corners and free ends, where the two faces of a wall would
## otherwise leave a slit.
func _build_posts(f: int, batch: InteriorKit.Batch) -> void:
	for j in range(1, _rows):
		for i in range(1, _cols):
			var n := _solid(_vkind(f, i, j - 1))
			var s := _solid(_vkind(f, i, j))
			var w := _solid(_hkind(f, i - 1, j))
			var e := _solid(_hkind(f, i, j))
			if not (n or s or w or e) or (n and s and not w and not e) or (w and e and not n and not s):
				continue
			var nw := _room(f, i - 1, j - 1)
			var ne := _room(f, i, j - 1)
			var sw := _room(f, i - 1, j)
			var se := _room(f, i, j)
			var faces := [nw if nw != "" else ne, ne if ne != "" else se,
				se if se != "" else sw, sw if sw != "" else nw]
			var corner := Vector3(CELL * i, CELL * f, CELL * j)
			for side in 4:
				var room: String = faces[side]
				if room == "":
					continue
				var xf := Transform3D(_side_basis(side), corner + SIDE_DIR[side] * POST)
				var squeeze := Transform3D(Basis.from_scale(Vector3(POST * 2.0 / CELL, 1.0, 1.0)),
					Vector3(0.0, 0.0, -(CELL * 0.5 - 0.1)))
				_put(batch, "wall" + layout.style_for(room)[1], xf * squeeze)


func _solid(kind: Edge) -> bool:
	return kind != Edge.NONE and kind != Edge.SHELL


# --- stairs ------------------------------------------------------------------


func _build_stairs(f: int, batch: InteriorKit.Batch, shapes: Array) -> void:
	for stair: InteriorStair in layout.stairs:
		if not _valid_stair(stair) or stair.storey != f:
			continue
		var g := _inset_flight(stair, _flight(stair))
		var width: float = g["width"]
		var stretch := Basis.from_scale(Vector3(width / 2.0, 1.0, stair.length_cells / 2.0))
		var xf := Transform3D(_side_basis(stair.direction) * stretch,
			(g["top"] as Vector3) + Vector3(0.0, CELL, 0.0))
		_put(batch, stair.stair_piece, xf, false)
		if stair.guard_piece != "":
			_put(batch, stair.guard_piece, xf, false)
		_stair_shapes(g, shapes)


## [param g] narrowed by [member InteriorStair.inset] on the lane's outer side
## (both sides for a FULL lane); only the steps, guards and ramp use it.
func _inset_flight(stair: InteriorStair, g: Dictionary) -> Dictionary:
	if stair.inset <= 0.0:
		return g
	var across: Vector3 = g["across"]
	var move := Vector3.ZERO
	var cut := stair.inset * 2.0
	if stair.lane == InteriorStair.Lane.LOW:
		move = across * (stair.inset * 0.5)
		cut = stair.inset
	elif stair.lane == InteriorStair.Lane.HIGH:
		move = -across * (stair.inset * 0.5)
		cut = stair.inset
	var out := g.duplicate()
	out["width"] = (g["width"] as float) - cut
	out["bottom"] = (g["bottom"] as Vector3) + move
	out["top"] = (g["top"] as Vector3) + move
	return out


## A smooth ramp under the steps (starting one lip up so the bottom step still
## reads as a step) and a guard on each side.
func _stair_shapes(g: Dictionary, shapes: Array) -> void:
	var lo := _k * (g["bottom"] as Vector3)
	var hi := _k * ((g["top"] as Vector3) + Vector3(0.0, CELL, 0.0))
	var run := Vector3(hi.x - lo.x, 0.0, hi.z - lo.z)
	var dir := run.normalized()
	var rise := hi.y - lo.y
	var lip := 0.1
	var flat := run.length() * lip / rise
	var kit_across: Vector3 = g["across"]
	var width: float = g["width"]
	var across := (_k.basis * kit_across).normalized()
	var half := (_k.basis * (kit_across * width * 0.5)).length()
	var points := PackedVector3Array()
	for sgn: float in [-1.0, 1.0]:
		var o := across * half * sgn
		points.append(lo + o)
		points.append(lo + o + Vector3.UP * lip)
		points.append(hi + o - dir * flat)
		points.append(hi + o)
		points.append(Vector3(hi.x, lo.y, hi.z) + o)
	var wedge := ConvexPolygonShape3D.new()
	wedge.points = points
	shapes.append([wedge, Transform3D.IDENTITY])
	# Guards: a slab along each side, 1.2 m deep square to the slope, cut with
	# plumb ends at the first and last step. A box tilted with the slope stuck
	# out past the bottom step about half a metre at head height (an invisible
	# wall on the landing beside the newel post).
	var start := lo + Vector3.UP * lip
	var slope := hi - start
	var rise_up := 1.2 * slope.length() / maxf(Vector2(slope.x, slope.z).length(), 0.001)
	for sgn: float in [-1.0, 1.0]:
		var guard := PackedVector3Array()
		for inset: float in [0.0, 0.08]:
			var o := across * (half - inset) * sgn
			guard.append(start + o)
			guard.append(start + o + Vector3.UP * rise_up)
			guard.append(hi + o)
			guard.append(hi + o + Vector3.UP * rise_up)
		var slab := ConvexPolygonShape3D.new()
		slab.points = guard
		shapes.append([slab, Transform3D.IDENTITY])


## Trim and rails around the hole each flight cuts in the storey it reaches.
func _build_hole_edges(f: int, batch: InteriorKit.Batch, shapes: Array) -> void:
	for stair: InteriorStair in layout.stairs:
		if not _valid_stair(stair) or stair.storey + 1 != f:
			continue
		var g := _flight(stair)
		var dir: Vector3 = g["dir"]
		var across: Vector3 = g["across"]
		var half: float = g["width"] * 0.5
		var bottom: Vector3 = (g["bottom"] as Vector3) + Vector3(0.0, CELL, 0.0)
		var top: Vector3 = (g["top"] as Vector3) + Vector3(0.0, CELL, 0.0)
		# [from, to, normal into the hole, railed]; the arrival edge stays open.
		var edges := [
			[bottom - across * half, bottom + across * half, dir, true],
			[top - across * half, top + across * half, -dir, false],
			[bottom - across * half, top - across * half, across, true],
			[bottom + across * half, top + across * half, -across, true],
		]
		# An inset flight runs along a wall: no slab trim on that side (it
		# would show through the wall from outside).
		var walled: Array[int] = []
		if stair.inset > 0.0:
			if stair.lane != InteriorStair.Lane.HIGH:
				walled.append(2)
			if stair.lane != InteriorStair.Lane.LOW:
				walled.append(3)
		for i in edges.size():
			var edge: Array = edges[i]
			if not walled.has(i):
				_hole_trim(f, batch, edge[0], edge[1], edge[2])
			if edge[3]:
				_hole_rails(f, batch, shapes, stair.rail_piece, edge[0], edge[1], edge[2])


## Trim and rails where a floor of storey [param f] meets one of its open
## cells ([member InteriorFloorPlan.voids]).
func _build_void_edges(f: int, batch: InteriorKit.Batch, shapes: Array) -> void:
	var plan := layout.floors[f]
	if f < 1 or plan == null or plan.voids.is_empty():
		return
	for cell: Vector2i in plan.voids:
		if _room(f, cell.x, cell.y) == "":
			continue
		var center := _cell_center(f, cell.x, cell.y)
		for side in 4:
			var dir := SIDE_DIR[side]
			var next := cell + Vector2i(roundi(dir.x), roundi(dir.z))
			if plan.voids.has(next) or _room(f, next.x, next.y) == "":
				continue
			var along := Vector3(-dir.z, 0.0, dir.x) * (CELL * 0.5)
			var mid := center + dir * (CELL * 0.5)
			_hole_trim(f, batch, mid - along, mid + along, -dir)
			if plan.void_rail_piece != "":
				_hole_rails(f, batch, shapes, plan.void_rail_piece, mid - along, mid + along, -dir)


## A flight from the storey below steps off across [param mid] (kit space).
func _arrival_at(f: int, mid: Vector3) -> bool:
	for stair: InteriorStair in layout.stairs:
		if not _valid_stair(stair) or stair.storey + 1 != f:
			continue
		var g := _flight(stair)
		var top: Vector3 = g["top"]
		var across: Vector3 = g["across"]
		var off := Vector3(mid.x - top.x, 0.0, mid.z - top.z)
		if absf(off.dot(g["dir"] as Vector3)) < 0.05 and absf(off.dot(across)) < (g["width"] as float) * 0.5 - 0.05:
			return true
	return false


## Slab edge seen from the stairs, between the ceiling below and the floor above.
func _hole_trim(f: int, batch: InteriorKit.Batch, from: Vector3, to: Vector3, normal: Vector3) -> void:
	var mid := (from + to) * 0.5
	var probe := mid - normal * 0.5
	var room := _room_at(f, probe)
	if room == "":
		room = _room_at(f - 1, probe)
	var wall := layout.style_for(room if room != "" else "h")[1]
	var xf := Transform3D(Basis(Vector3.UP, _yaw_toward(normal)), mid) \
		* Transform3D(Basis.from_scale(Vector3(from.distance_to(to) / CELL, 0.16 / CELL, 1.0)),
			Vector3(0.0, -0.08, -(CELL * 0.5 - 0.1)))
	_put(batch, "wall" + wall, xf, false)


func _hole_rails(f: int, batch: InteriorKit.Batch, shapes: Array, piece: String,
		from: Vector3, to: Vector3, normal: Vector3) -> void:
	var count := maxi(1, roundi(from.distance_to(to) / 2.0))
	var step := (to - from) / count
	for i in count:
		var a := from + step * i
		var b := a + step
		var mid := (a + b) * 0.5
		if _rail_blocked(f, mid, normal):
			continue
		var x := step.normalized()
		var z := x.cross(Vector3.UP)
		var end := b
		if z.dot(normal) < 0.0:
			x = -x
			z = -z
			end = a
		var length := step.length()
		_put(batch, piece, Transform3D(Basis(x, Vector3.UP, z) * Basis.from_scale(Vector3(length / 2.0, 1.0, 1.0)), end), false)
		var box := BoxShape3D.new()
		box.size = Vector3((_k.basis * step).length(), 1.1, 0.12)
		var center := _k * (mid - normal * 0.06) + Vector3.UP * 0.6
		shapes.append([box, Transform3D(Basis((_k.basis * x).normalized(), Vector3.UP,
			(_k.basis * z).normalized()), center)])


## A rail is redundant on a wall line or beside a flight that starts here.
func _rail_blocked(f: int, mid: Vector3, normal: Vector3) -> bool:
	if _arrival_at(f, mid):
		return true
	var on_x := absf(normal.x) > 0.5
	var line := mid.x if on_x else mid.z
	var snapped := roundi(line / CELL)
	if absf(line - snapped * CELL) < 0.01:
		if on_x:
			if snapped <= 0 or snapped >= _cols or _vkind(f, snapped, floori(mid.z / CELL)) != Edge.NONE:
				return true
		elif snapped <= 0 or snapped >= _rows or _hkind(f, floori(mid.x / CELL), snapped) != Edge.NONE:
			return true
	var probe := Vector2(mid.x - normal.x * 0.05, mid.z - normal.z * 0.05)
	for rect: Rect2 in _flights[f]:
		if rect.grow(0.01).has_point(probe):
			return true
	return false


# --- nodes -------------------------------------------------------------------


func _storey_layer(f: int) -> int:
	return storey_layer(f)


## Render layer bit of storey [param f]'s insides.
static func storey_layer(f: int) -> int:
	return 1 << (STOREY_LAYER - 1 + posmod(f, STOREY_LAYERS))


## Cull mask of a lamp inside storey [param f]: that storey and layer 1 (and
## the first-person layer, which stands in for layer 1 on the local view).
static func inside_lamp_mask(f: int) -> int:
	return storey_layer(f) | SHARED_LAYER | FP_MASK


## [param mask] without the first-person layer: for every camera over the
## shared world that is not the local player's eye ([constant FP_LAYER]).
static func without_fp(mask: int) -> int:
	return mask & ~FP_MASK


## Cull mask for a lamp a player puts at [param world] (a grow light): its
## storey and layer 1 inside a building, [constant OUTSIDE_LIGHT_MASK] outdoors.
static func lamp_mask_at(world: Vector3, tree: SceneTree) -> int:
	var b := around(world, tree)
	if b == null:
		return OUTSIDE_LIGHT_MASK
	return inside_lamp_mask(b._storey_at(b.to_local(world).y))


func _spawn(data: Dictionary) -> void:
	var storeys: Array = data["storeys"]
	for f in storeys.size():
		var storey: Dictionary = storeys[f]
		var mesh: ArrayMesh = storey["mesh"]
		if mesh != null:
			var mi := MeshInstance3D.new()
			mi.name = "Storey%d" % f
			mi.mesh = mesh
			mi.layers = _storey_layer(f)
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			PropCuller.scale_range(mi, view_distance)
			mi.visibility_range_end_margin = 4.0
			_generated.add_child(mi)
		var skin: ArrayMesh = storey.get("skin")
		if skin != null:
			var sk := MeshInstance3D.new()
			sk.name = "Storey%dSkin" % f
			sk.mesh = skin
			sk.layers = SHARED_LAYER
			sk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			PropCuller.scale_range(sk, view_distance)
			sk.visibility_range_end_margin = 4.0
			_generated.add_child(sk)
		var body := StaticBody3D.new()
		body.name = "Storey%dBody" % f
		body.collision_layer = 1
		body.collision_mask = 0
		_generated.add_child(body)
		if storey["soup"] != null:
			var soup := CollisionShape3D.new()
			soup.shape = storey["soup"]
			body.add_child(soup)
		for entry: Array in storey["shapes"]:
			var col := CollisionShape3D.new()
			col.shape = entry[0]
			col.transform = entry[1]
			body.add_child(col)
	var room_lights := {}
	for entry: Dictionary in data["lights"]:
		var light := OmniLight3D.new()
		var key := Vector2i(int(entry["storey"]), int(entry.get("room", -1)))
		if not room_lights.has(key):
			room_lights[key] = []
		(room_lights[key] as Array).append(light)
		light.position = entry["position"]
		light.omni_range = entry["range"]
		light.light_color = entry.get("color", light_color)
		light.light_energy = light_energy
		light.light_specular = 0.0
		light.light_cull_mask = inside_lamp_mask(int(entry["storey"]))
		light.shadow_enabled = false
		light.distance_fade_enabled = true
		PropCuller.scale_range(light, light_fade_distance)
		light.distance_fade_length = 8.0
		_generated.add_child(light)
	if not Engine.is_editor_hint():
		var switch_script := load(SWITCH_SCRIPT) as GDScript
		for entry: Dictionary in data.get("switches", []):
			var key := Vector2i(int(entry["storey"]), int(entry["room"]))
			var sw := switch_script.new() as Node3D
			sw.name = "LightSwitch%d_%d" % [key.x, key.y]
			sw.transform = entry["xform"]
			sw.call(&"setup", room_lights.get(key, []), _storey_layer(key.x))
			_generated.add_child(sw)
	_door_nodes.clear()
	for entry: Dictionary in data["doors"]:
		_door_nodes.append(null)
		var scene := door_scene
		if entry.get("shell", false) and shell_door_scene != null:
			scene = shell_door_scene
		elif entry.get("entry", false) and entry_door_scene != null:
			scene = entry_door_scene
		if scene == null:
			continue
		var door := scene.instantiate() as Node3D
		if door == null:
			continue
		# A fixed name on every peer. Left to add_child, the second door in a
		# parent got an "@KitDoor@<n>" name from a per-process counter, so the
		# host's open / close RPCs (and the client's E) missed it on clients.
		door.name = "Door%d" % (_door_nodes.size() - 1)
		_door_nodes[-1] = door
		# Street doors and doors on the outer edge face both ways: on the
		# shared layer, lit by the Sun and street lamps outside and by the
		# lamps inside.
		var both_ways: bool = entry.get("shell", false) or entry.get("outer", false)
		_fit_door(door, entry["scale"], SHARED_LAYER if both_ways else _storey_layer(entry["storey"]))
		door.transform = entry["xform"]
		if lock_entry_doors and entry.get("entry", false) and not entry.get("shell", false) \
				and not Engine.is_editor_hint():
			door.set("lockpick_only", true)
		if entry.get("shell", false):
			_exterior.add_child(door)
			if street_door_view_distance > 0.0:
				for node: Node in door.find_children("*", "GeometryInstance3D", true, false):
					PropCuller.scale_range(node, street_door_view_distance)
		else:
			_generated.add_child(door)
			_no_sun_shadow(door)


## Door scenes are authored for the 4 m kit. Stretch their meshes (never their
## nodes, the panel becomes a physics body) to the shell's cell size.
func _fit_door(door: Node3D, s: Vector3, layer: int) -> void:
	var model := door.get_node_or_null(^"Model") as Node3D
	if model == null:
		model = door
	for node: Node in model.find_children("*", "Node3D", true, false):
		var n3 := node as Node3D
		n3.position *= s
		var mi := n3 as MeshInstance3D
		if mi != null and mi.mesh != null:
			mi.mesh = _scaled_mesh(mi.mesh, s)
			mi.layers = layer


static func _scaled_mesh(mesh: Mesh, s: Vector3) -> Mesh:
	var key := "%d %s" % [mesh.get_instance_id(), s]
	if _scaled.has(key):
		return _scaled[key]
	var out := ArrayMesh.new()
	for i in mesh.get_surface_count():
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		st.append_from(mesh, i, Transform3D(Basis.from_scale(s), Vector3.ZERO))
		st.set_material(InteriorKit.finish(mesh.surface_get_material(i)))
		st.commit(out)
	_scaled[key] = out
	return out


# --- furnishing --------------------------------------------------------------


func _finish_furnishing() -> void:
	await get_tree().process_frame
	if not is_inside_tree():
		return
	_light_lamps()
	# Shop fixtures stay live nodes so a bought shop can clear them.
	_tag_shop_fixtures()
	# Baking frees the static items, so beds and couches are read first.
	_capture_apartment_props()
	_capture_hand_stairs()
	var decor := get_node_or_null(decor_path)
	if bake_static_furnishing and _bake_levels() > 0:
		for path: NodePath in furnishing_paths:
			var root := get_node_or_null(path) as Node3D
			if root != null:
				_bake_furnishing(root, root == decor)
		for path: NodePath in shell_bake_paths:
			var shell := get_node_or_null(path) as Node3D
			if shell != null:
				_bake_furnishing(shell, false, false)
	else:
		if decor != null:
			for item: Node3D in _decor_items(decor):
				_collide(item)
		# Shop fixtures under Furniture are solid too (as in the bake).
		for path: NodePath in furnishing_paths:
			var root := get_node_or_null(path)
			if root != null and root != decor:
				for item: Node3D in _decor_items(root):
					if item.has_meta(SHOP_FIXTURE):
						_collide(item)
	_build_stashes()
	_build_marker_switches()
	_index_flat_items()
	_unshadow_contents()
	_settle_inside_auto()
	if occupancy > 0.0 and not _apt_props.is_empty():
		_residents = (load(RESIDENTS_SCRIPT) as GDScript).new()
		_residents.name = "Residents"
		add_child(_residents)
		_residents.call("setup", self)
	_furnished = true
	if _shop_bare:
		set_shop_bare(true)
	for apt: int in _owned_flats.keys():
		_apply_flat(apt, true)
	furnished.emit()


## Nothing inside casts a sun shadow: the shell already shades the rooms, and
## furniture shadows only cost shadow-map draws (about 40% of an awake
## building's draw calls). Live furniture (scripted, lamps, shelves) included.
func _unshadow_contents() -> void:
	for path: NodePath in furnishing_paths:
		var root := get_node_or_null(path)
		if root != null:
			_no_sun_shadow(root)


static func _no_sun_shadow(root: Node) -> void:
	for node: Node in root.find_children("*", "GeometryInstance3D", true, false):
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## Hand-lit interiors (no layout lights): each Marker3D child named
## "LightSwitch..." becomes a wall switch for the lights placed directly under
## [member furnishing_paths]. Props with their own lamps keep their own toggle.
func _build_marker_switches() -> void:
	if not light_switches:
		return
	var markers: Array[Marker3D] = []
	for child: Node in get_children():
		if child is Marker3D and String(child.name).begins_with("LightSwitch"):
			markers.append(child as Marker3D)
	if markers.is_empty():
		return
	var lights: Array = []
	for path: NodePath in furnishing_paths:
		var root := get_node_or_null(path)
		if root == null:
			continue
		for child: Node in root.get_children():
			if child is Light3D:
				lights.append(child)
	var switch_script := load(SWITCH_SCRIPT) as GDScript
	for marker: Marker3D in markers:
		var sw := switch_script.new() as Node3D
		sw.name = "Switch_" + String(marker.name)
		sw.call(&"setup", lights, _storey_layer(_storey_at(_local_xform(marker).origin.y)))
		marker.add_child(sw)


# --- ownership ----------------------------------------------------------------


## A household-owned flat is bare: its furniture, stashes and resident go, and
## its entry door opens without a pick. [param apt] -1 is the halls and lobby
## (the whole building was bought). Runs on every peer from replicated state.
func set_flat_owned(apt: int, owned: bool) -> void:
	if owned == _owned_flats.has(apt):
		return
	if owned:
		_owned_flats[apt] = true
	else:
		_owned_flats.erase(apt)
	if _furnished:
		_apply_flat(apt, owned)


func is_flat_owned(apt: int) -> bool:
	return _owned_flats.has(apt) or _owned_flats.has(-1)


func owned_flats() -> Array:
	return _owned_flats.keys()


# --- wall paint ([WallTint]) ------------------------------------------------------

## Furniture is baked and the shells too, so their meshes are final.
func is_furnished() -> bool:
	return _furnished


## The room at [param local] (this node's space) as "storey:letter:flat"
## (flat -1: halls), or "" off the layout or outside every room. A layout
## room is one letter on one storey; a hand-built shell has none.
func paint_room_at(local: Vector3) -> String:
	if _data.is_empty() or not _data.has("rooms"):
		return ""
	var k: Transform3D = _data["k"]
	var cols := int(_data["cols"])
	var rows := int(_data["rows"])
	var levels := int(_data["levels"])
	var kit := k.affine_inverse() * local
	var f := clampi(floori((kit.y + 0.2) / CELL), 0, levels - 1)
	var c := floori(kit.x / CELL)
	var r := floori(kit.z / CELL)
	if c < 0 or r < 0 or c >= cols or r >= rows:
		return ""
	var letter := (_data["rooms"][f] as PackedStringArray)[c + r * cols]
	if letter.to_upper() == letter.to_lower():
		return ""
	var apt := int((_data["cell_apt"] as Dictionary).get(Vector3i(c, r, f), -1))
	return "%d:%s:%d" % [f, letter, apt]


## Boxes (this node's space, one per cell, a storey high) of the room
## [param key] from [method paint_room_at].
func paint_room_boxes(key: String) -> Array[AABB]:
	var out: Array[AABB] = []
	var parts := key.split(":")
	if parts.size() != 3 or _data.is_empty() or not _data.has("rooms"):
		return out
	var f := int(parts[0])
	var letter := parts[1]
	var apt := int(parts[2])
	var cols := int(_data["cols"])
	var rows := int(_data["rows"])
	if f < 0 or f >= (_data["rooms"] as Array).size():
		return out
	var k: Transform3D = _data["k"]
	var rooms: PackedStringArray = _data["rooms"][f]
	var cell_apt: Dictionary = _data["cell_apt"]
	for r in rows:
		for c in cols:
			if rooms[c + r * cols] != letter or int(cell_apt.get(Vector3i(c, r, f), -1)) != apt:
				continue
			out.append(k * AABB(Vector3(CELL * c, CELL * f, CELL * r), Vector3.ONE * CELL))
	return out


## Meshes that may carry wall surfaces: the generated storeys (not their
## outside skins) and the baked hand-built shells. All in this node's space.
func paint_meshes() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if _generated != null:
		for child: Node in _generated.get_children():
			if child is MeshInstance3D and not String(child.name).ends_with("Skin"):
				out.append(child as MeshInstance3D)
	for path: NodePath in shell_bake_paths:
		var baked := get_node_or_null(NodePath(String(path) + "/Baked"))
		if baked == null:
			continue
		for child: Node in baked.get_children():
			if child is MeshInstance3D:
				out.append(child as MeshInstance3D)
	return out


## [param node] is a collision body of this building's walls: a generated
## storey, or a plain static body of a hand-built shell (its baked bodies and
## the wall boxes under it), not furniture, doors or props.
func is_shell_body(node: Node) -> bool:
	if not (node is StaticBody3D) or node is AnimatableBody3D or not is_ancestor_of(node):
		return false
	if _generated != null and node.get_parent() == _generated:
		return String(node.name).begins_with("Storey")
	for path: NodePath in shell_bake_paths:
		var shell := get_node_or_null(path)
		if shell == null or not shell.is_ancestor_of(node):
			continue
		var at := node
		while at != shell:
			if at.get_script() != null:
				return false
			at = at.get_parent()
		return true
	return false


# --- shops ---------------------------------------------------------------------

## Turf business whose shopkeeper stands in this hollow, or empty.
func shop_business() -> StringName:
	if not _shop_checked:
		_shop_checked = true
		for row: Dictionary in TurfCatalog.businesses():
			if holds_point(_shopkeeper_at(StringName(row["id"])), 0.5):
				_shop_business = StringName(row["id"])
				break
	return _shop_business


## Meta set on a shop fixture whose business [method claim_business]
## changed: the id the scene gave it.
const CLAIMED_FROM_META := &"business_claimed_from"


## The Turf business a shop fixture under [param node] really serves. A shop
## scene gives its fixtures (shelves, counter, store spots, computer, store
## zone) its first copy's id, so a second copy placed without overrides would
## join the first shop. Such a fixture takes the business whose shopkeeper
## stands in its own shop hollow instead (and gets [constant
## CLAIMED_FROM_META]). [param declared] stays when it is empty, not a Turf
## shop, its own shopkeeper is in this hollow, or no other shopkeeper is.
static func claim_business(node: Node, declared: StringName) -> StringName:
	if declared == &"" or Engine.is_editor_hint() or TurfCatalog.business(declared).is_empty():
		return declared
	var hollow: BuildingInterior = null
	var at := node.get_parent()
	while at != null and hollow == null:
		hollow = at as BuildingInterior
		at = at.get_parent()
	if hollow == null or not hollow.is_inside_tree():
		return declared
	var turf := hollow.get_tree().root.get_node_or_null(^"Turf")
	if turf == null or not turf.has_method(&"vendor_node"):
		return declared
	var own := turf.call(&"vendor_node", declared) as Node3D
	if own != null and hollow.holds_point(own.global_position, 0.5):
		return declared
	for row: Dictionary in TurfCatalog.businesses():
		var id := StringName(row["id"])
		if id == declared:
			continue
		var vendor := turf.call(&"vendor_node", id) as Node3D
		if vendor != null and hollow.holds_point(vendor.global_position, 0.5):
			node.set_meta(CLAIMED_FROM_META, declared)
			return id
	return declared


## Where [param business]'s shopkeeper stands: the live vendor when the city
## has one (a shop moved by hand takes its vendor along; the catalog's `at`
## can be left behind, as Midtown Pizza's was), else the catalog spot.
static func _shopkeeper_at(business: StringName) -> Vector3:
	var turf: Node = null
	if not Engine.is_editor_hint() and Engine.get_main_loop() is SceneTree:
		turf = (Engine.get_main_loop() as SceneTree).root.get_node_or_null(^"Turf")
	if turf != null and turf.has_method(&"shop_position"):
		return turf.call(&"shop_position", business)
	return TurfCatalog.business(business).get("at", Vector3.INF)


## Shop floor furniture (shelves, racks, fridges, tables, carts, plants...) is
## tagged before baking so it stays live and a bought shop can clear it for
## the crew's own layout. Walls, floors, ceilings, doors, lights, signs, the
## counter by the shopkeeper, the back-office desk and storage stay put.
func _tag_shop_fixtures() -> void:
	var business := shop_business()
	if business == &"":
		return
	var keep_at: Array[Vector3] = []
	var vendor_at := _shopkeeper_at(business)
	var items: Array[Node3D] = []
	for path: NodePath in furnishing_paths:
		var root := get_node_or_null(path)
		if root != null:
			items.append_array(_decor_items(root))
	for item: Node3D in items:
		if item.scene_file_path.contains("store_computer"):
			keep_at.append(item.global_position)
	var structural := RegEx.create_from_string(SHOP_KEEP_PATTERN)
	for item: Node3D in items:
		# Sale shelves always go, whatever they are called ("WallShelf").
		var shelf := item is StoreShelf or not item.find_children("*", "StoreShelf", true, false).is_empty()
		var label := "%s %s" % [item.name, item.scene_file_path.get_file()]
		var at := item.global_position
		var by_counter := Vector2(at.x - vendor_at.x, at.z - vendor_at.z).length() < SHOP_COUNTER_KEEP
		if by_counter and not shelf:
			# The counter (a desk, the till on it): baked into the navmesh like
			# a wall, so the keeper's gap behind it stays walkable.
			item.set_meta(NpcNav.WORLD_META, true)
		if not shelf and structural.search(label) != null:
			continue
		if item is StorageContainer or not item.find_children("*", "StorageContainer", true, false).is_empty():
			continue
		if by_counter:
			continue
		var by_desk := false
		for desk: Vector3 in keep_at:
			if Vector2(at.x - desk.x, at.z - desk.z).length() < SHOP_DESK_KEEP:
				by_desk = true
		if by_desk:
			continue
		item.set_meta(SHOP_FIXTURE, business)
		# A model inside its own collision body (a grocery "Rack" StaticBody3D
		# over its Model): the body is the fixture, so hiding it takes the
		# collision with it instead of leaving an invisible wall.
		var fixture: Node3D = _fixture_body(item)
		if fixture == null:
			fixture = item
		elif _shop_fixtures.has(fixture):
			continue
		fixture.set_meta(SHOP_FIXTURE, business)
		# Baked from its footprint, not the world parse: hiding or taking it
		# down is a cheap rebake ([method NpcNav.prop_changed]).
		fixture.add_to_group(NpcNav.MOVABLE_GROUP)
		_shop_fixtures.append(fixture)


## The plain collision body (no scene of its own, not a furnishing root) that
## [param item] stands in, or null.
func _fixture_body(item: Node3D) -> PhysicsBody3D:
	var body := item.get_parent() as PhysicsBody3D
	if body == null or body.scene_file_path != "":
		return null
	for path: NodePath in furnishing_paths:
		if get_node_or_null(path) == body:
			return null
	return body


## Every peer, from replicated shop state: hide (and switch off) the stock
## fixtures of a shop the crew fitted out itself, or bring them back.
func set_shop_bare(bare: bool) -> void:
	_shop_bare = bare
	for entry: Variant in _shop_fixtures:
		if not is_instance_valid(entry):
			continue
		var item := entry as Node3D
		item.visible = not bare
		item.process_mode = Node.PROCESS_MODE_DISABLED if bare else Node.PROCESS_MODE_INHERIT
		if item is StoreShelf:
			(item as StoreShelf).retired = bare
		for shelf: Node in item.find_children("*", "StoreShelf", true, false):
			(shelf as StoreShelf).retired = bare
		# Host: hidden fixtures stop being holes in the navmesh (and walls
		# for detours); shown again, they are both. One with no collision
		# (a cup, a pizza on a table) was never in the navmesh: no rebake.
		item.set_meta(NavObstacles.OFF_META, bare)
		if not NavObstacles._shapes(item).is_empty():
			NpcNav.prop_changed(item)


func is_shop_bare() -> bool:
	return _shop_bare


func shop_fixture_count() -> int:
	return _shop_fixtures.size()


# --- street door ---------------------------------------------------------------

## Frame clearance from the street door's edge.
const STREET_DOOR_GAP := 0.7
## Wall wanted past the frame on the side it picks.
const STREET_SIDE_RUN := 1.9
## A door this close (m) to the hollow's side wall counts as a street door
## (storage units keep theirs at the back of a porch).
const STREET_DOOR_SLACK := 3.5
## Hand-built shop fronts with no swing door.
const STREET_FRONT_PATTERN := "(?i)^(storefront|entrance|frontdoor|doorway)"


## The foot of the outside wall beside the ground-floor street door (where
## [Turf] raiders walk in from), this node's space, +Z out to the street;
## `away` is the sign of +X that leads away from the door.
## `{"xf": Transform3D, "away": float, "source": String}`, the source being
## "opening" (shell opening), "door" (a swing door in a side wall), "layout"
## (the floor plan's ground-floor way in) or "front" (a shop's storefront
## piece). Empty when there is no way in at ground level. Swing doors that
## have not bound their panel yet are skipped.
func street_door_frame() -> Dictionary:
	var door := AABB()
	var found := false
	for box: AABB in shell_openings:
		if box.position.y <= interior_min.y + 0.3 and (not found or box.size.y > door.size.y):
			door = box
			found = true
	if found:
		var c := door.get_center()
		var out := _nearest_side(c)
		var along := Vector3.UP.cross(out)
		var half := absf(door.size.dot(along)) * 0.5
		var outer := maxf(door.position.dot(out), door.end.dot(out))
		return _street_frame_at(c + out * (outer - c.dot(out)), out, half, "opening")
	# Hand-built shells: a ground-floor swing door in a wall facing out.
	var best: Node3D = null
	var best_key := INF
	var best_out := Vector3.ZERO
	var best_at := Vector3.ZERO
	if is_inside_tree():
		for node: Node in get_tree().get_nodes_in_group(&"swing_door"):
			var sd := node as Node3D
			if sd == null or not is_ancestor_of(sd) or not sd.has_method(&"doorway_point") \
					or (_generated != null and _generated.is_ancestor_of(sd)):
				continue
			if float(sd.call(&"passage_half_width")) <= 0.0:
				# Doors bind their panel a frame after they enter the tree.
				continue
			var at := to_local(sd.call(&"doorway_point") as Vector3)
			if at.y > interior_min.y + 2.2:
				continue
			# The side wall the door faces, on the door's side of the middle.
			var normal := global_basis.inverse() * (sd.call(&"passage_normal") as Vector3)
			var out := Vector3.ZERO
			for dir: Vector3 in SIDE_DIR:
				if dir.dot(normal.normalized()) > 0.9 or dir.dot(normal.normalized()) < -0.9:
					out = dir if (at - (interior_min + interior_max) * 0.5).dot(dir) > 0.0 else -dir
			if out == Vector3.ZERO:
				continue
			var gap := absf(_side_plane(out) - at.dot(out))
			if gap > STREET_DOOR_SLACK:
				continue
			if gap < best_key:
				best_key = gap
				best = sd
				best_out = out
				best_at = at
	if best != null:
		var half_w := maxf(float(best.call(&"passage_half_width")), 0.4)
		return _street_frame_at(best_at + best_out * 0.12, best_out, half_w, "door")
	# The layout's own ways in on the ground floor (doors, arches, open fronts).
	for way: Array in _data.get("ways_in", []):
		var k: Transform3D = _data["k"]
		var dir: Vector3 = way[1]
		var half := (k.basis * (Vector3.UP.cross(dir) * float(way[2]))).length()
		return _street_frame_at(k * (way[0] as Vector3), dir, half, "layout")
	# Shop fronts: a storefront or entrance piece on a side wall.
	var front := RegEx.create_from_string(STREET_FRONT_PATTERN)
	for node: Node in find_children("*", "Node3D", true, false):
		if not front.search(String(node.name)) or (_generated != null and _generated.is_ancestor_of(node)):
			continue
		var at := _mean_local(node as Node3D)
		var out := _nearest_side(at)
		return _street_frame_at(at + out * (_side_plane(out) - at.dot(out)), out, 1.0, "front")
	return {}


## Middle of [param node]'s direct 3D children (or the node), this node's space.
func _mean_local(node: Node3D) -> Vector3:
	var sum := Vector3.ZERO
	var n := 0
	for child: Node in node.get_children():
		if child is Node3D:
			sum += to_local((child as Node3D).global_position)
			n += 1
	return sum / n if n > 0 else to_local(node.global_position)


## Ground-floor ways in on the layout's boundary, kit space, best first:
## [middle of the edge, out, half width, rank]. Rank 0 is a door, doorway,
## arch or shell opening; 1 an open stretch ('.', the shell has the door
## somewhere along it), whose half width keeps the frame off the whole stretch.
func _ways_in() -> Array:
	var out: Array = []
	if _levels == 0:
		return out
	# side, cells along it, edge kind, room inside, point on the edge
	for side in 4:
		var count := _cols if side % 2 == 0 else _rows
		var run: Array[Vector3] = []
		for i in count + 1:
			var kind := Edge.WALL
			var p := Vector3.ZERO
			if i < count:
				match side:
					0:
						kind = _hkind(0, i, 0) if _room(0, i, 0) != "" else Edge.WALL
						p = Vector3(CELL * i + CELL * 0.5, 0.0, 0.0)
					1:
						kind = _vkind(0, _cols, i) if _room(0, _cols - 1, i) != "" else Edge.WALL
						p = Vector3(CELL * _cols, 0.0, CELL * i + CELL * 0.5)
					2:
						kind = _hkind(0, i, _rows) if _room(0, i, _rows - 1) != "" else Edge.WALL
						p = Vector3(CELL * i + CELL * 0.5, 0.0, CELL * _rows)
					3:
						kind = _vkind(0, 0, i) if _room(0, 0, i) != "" else Edge.WALL
						p = Vector3(0.0, 0.0, CELL * i + CELL * 0.5)
			if kind == Edge.NONE:
				run.append(p)
				continue
			if not run.is_empty():
				out.append([(run[0] + run[-1]) * 0.5, SIDE_DIR[side], CELL * 0.5 * run.size(), 1])
				run.clear()
			if kind in [Edge.DOOR, Edge.ENTRY, Edge.DOORWAY, Edge.ARCH, Edge.SHELL]:
				out.append([p, SIDE_DIR[side], CELL * 0.25, 0])
	out.sort_custom(func(a: Array, b: Array) -> bool: return int(a[3]) < int(b[3]))
	return out


## Frame beside a door centred on [param at] (on the outer wall line) in the
## side facing [param out], on whichever side of the door has more wall.
func _street_frame_at(at: Vector3, out: Vector3, half_door: float, source: String) -> Dictionary:
	var along := Vector3.UP.cross(out)
	var reach := half_door + STREET_DOOR_GAP
	var lo := minf(interior_min.dot(along), interior_max.dot(along))
	var hi := maxf(interior_min.dot(along), interior_max.dot(along))
	var room_pos := hi - (at.dot(along) + reach)
	var room_neg := (at.dot(along) - reach) - lo
	var away := 1.0 if room_pos >= STREET_SIDE_RUN or room_pos >= room_neg else -1.0
	var origin := at + along * away * reach
	origin.y = interior_min.y
	return {"xf": Transform3D(Basis(along, Vector3.UP, out), origin), "away": away,
		"source": source}


## Outward unit normal of the hollow's side wall nearest [param p] (local).
func _nearest_side(p: Vector3) -> Vector3:
	var faces := [
		[absf(p.x - interior_min.x), Vector3.LEFT],
		[absf(p.x - interior_max.x), Vector3.RIGHT],
		[absf(p.z - interior_min.z), Vector3.FORWARD],
		[absf(p.z - interior_max.z), Vector3.BACK],
	]
	faces.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	return faces[0][1]


## Offset of the hollow's side wall facing [param out] along [param out].
func _side_plane(out: Vector3) -> float:
	return maxf(interior_min.dot(out), interior_max.dot(out))


## Size of one layout cell and one storey, this node's space.
func cell_size() -> Vector3:
	if _data.is_empty():
		return Vector3.ONE * CELL
	var k: Transform3D = _data["k"]
	return k.basis.get_scale() * CELL


## Cell centres of a flat at floor height, this node's space.
func apartment_local_cells(index: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	if index < 0 or index >= apartment_count():
		return out
	var k: Transform3D = _data["k"]
	var apt: Dictionary = _data["apartments"][index]
	for cell: Vector2i in apt["cells"]:
		out.append(k * Vector3(CELL * cell.x + CELL * 0.5, CELL * int(apt["storey"]), CELL * cell.y + CELL * 0.5))
	return out


func _index_flat_items() -> void:
	_flat_items.clear()
	_flat_parents.clear()
	var roots: Array[Node] = []
	for path: NodePath in furnishing_paths:
		var root := get_node_or_null(path)
		if root != null:
			roots.append(root)
	var items: Array[Node3D] = []
	for root: Node in roots:
		var baked := root.get_node_or_null(^"Baked")
		for item: Node3D in _decor_items(root):
			if baked == null or not baked.is_ancestor_of(item):
				items.append(item)
	for child: Node in get_children():
		# Props dropped straight under the building (a lock-up's bed).
		if child is Node3D and child.scene_file_path.begins_with(PROP_SCENES) and not roots.has(child):
			items.append(child as Node3D)
	for slot: Node3D in _loose_slots:
		if slot.get_child_count() > 0:
			items.append(slot.get_child(0) as Node3D)
	for item: Node3D in items:
		var box := _item_box(item)
		var at := _local_xform(item).origin
		if box.size != Vector3.ZERO:
			at = Vector3(box.get_center().x, box.position.y + 0.1, box.get_center().z)
		_file_flat_item(_wipe_apt(item, at), item)
	var stashes := _generated.get_node_or_null(^"Stashes") if _generated != null else null
	if stashes != null:
		for child: Node in stashes.get_children():
			var parts := String(child.name).trim_prefix("Stash").split("_")
			if parts.size() == 2 and parts[0].is_valid_int():
				_file_flat_item(int(parts[0]), child as Node3D)


func _file_flat_item(apt: int, item: Node3D) -> void:
	if item == null:
		return
	if not _flat_items.has(apt):
		_flat_items[apt] = []
	(_flat_items[apt] as Array).append(item)
	_flat_parents[item.get_instance_id()] = item.get_parent()


func _apply_flat(apt: int, owned: bool) -> void:
	var flats: Array = [apt]
	if apt == -1:
		# The whole place: every flat and the halls (a garage is all halls).
		for i in apartment_count():
			flats.append(i)
	for f: int in flats:
		var bare := owned or is_flat_owned(f)
		_strip_baked(f, bare)
		_strip_items(f, bare)
		for door: Node3D in apartment_doors(f):
			_open_to_household(door, bare)


func _strip_baked(apt: int, bare: bool) -> void:
	for path: NodePath in furnishing_paths:
		var baked := get_node_or_null(NodePath(String(path) + "/Baked"))
		if baked == null:
			continue
		for child: Node in baked.get_children():
			if int(child.get_meta(&"baked_apt", -2)) != apt:
				continue
			if child is MeshInstance3D:
				(child as MeshInstance3D).visible = not bare
			elif child is StaticBody3D:
				var body := child as StaticBody3D
				var layer := 0 if bare else 1
				if body.collision_layer != layer:
					body.collision_layer = layer
					# The navmesh still cut round the furniture: raiders could
					# not walk from room to room of a bought flat.
					if NpcNav.instance != null:
						NpcNav.instance.request_flat_rebake()


func _strip_items(apt: int, bare: bool) -> void:
	for entry: Variant in _flat_items.get(apt, []):
		if not is_instance_valid(entry):
			continue
		var item := entry as Node3D
		if bare and item.is_inside_tree():
			_drop_stored(item)
			item.get_parent().remove_child(item)
		elif not bare and not item.is_inside_tree():
			var parent: Variant = _flat_parents.get(item.get_instance_id())
			if is_instance_valid(parent):
				(parent as Node).add_child(item)


## Host: what a cleared storage piece held (props a crew stored in a garage
## bought before purchases cleared garages) wakes and drops to the floor
## instead of hanging where the shelf was.
func _drop_stored(item: Node3D) -> void:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		return
	for node: Node in item.find_children("*", "StorageVolume", true, false):
		for body: Variant in (node as StorageVolume).stored_bodies():
			if body is RigidBody3D and is_instance_valid(body):
				(body as RigidBody3D).sleeping = false


## Which flat a furnishing [param item] (its floor probe [param probe], this
## node's space) is cleared with: [constant FIXTURE_APT] for the building's
## own fittings and anything outside the hollow, else the flat it stands in
## (-1: the halls, or all of a garage).
func _wipe_apt(item: Node3D, probe: Vector3) -> int:
	if not _in_hollow(probe) or _property_keeps(item):
		return FIXTURE_APT
	return _apartment_at_local(probe)


func _in_hollow(local: Vector3) -> bool:
	return local == local.clamp(interior_min, interior_max)


## [param item] stays in a bought place: structure and fittings by name
## ([constant PROPERTY_KEEP_PATTERN]), doors, quest sockets, circuit fixtures.
func _property_keeps(item: Node3D) -> bool:
	if _keep_re == null:
		_keep_re = RegEx.create_from_string(PROPERTY_KEEP_PATTERN)
	if item.scene_file_path.contains(PROPERTY_KEEP_FOLDER) or _keep_re.search(String(item.name)) != null \
			or _keep_re.search(item.scene_file_path.get_file()) != null:
		return true
	return item.is_in_group(&"swing_door") or item is QuestSocket or item is CircuitNode \
		or not item.find_children("*", "QuestSocket", true, false).is_empty()


func _open_to_household(door: Node3D, owned: bool) -> void:
	if door == null or not is_instance_valid(door) or not lock_entry_doors:
		return
	door.set("lockpick_only", not owned)
	door.set("locked", not owned)
	if door.has_method(&"_refresh_verb"):
		door.call(&"_refresh_verb")


func _exit_tree() -> void:
	if Engine.is_editor_hint():
		return
	ActivationTicker.leave(self)
	for apt: Variant in _flat_items:
		for entry: Variant in _flat_items[apt]:
			if is_instance_valid(entry) and not (entry as Node).is_inside_tree():
				(entry as Node).queue_free()


# --- flats: furniture, stashes ------------------------------------------------


const STASH_WORDS := {
	"sideboard": "Sideboard", "cabinet": "Cabinet", "bookshelf": "Bookshelf",
	"shelves": "Shelves", "wardrobe": "Wardrobe", "dresser": "Dresser",
}
const STASHES_PER_FLAT := 2
## Loaded on demand: residents pull in the whole NPC stack, which this tool
## script should not drag into the editor.
const STASH_SCRIPT := "res://scripts/world/interior/apartment_stash.gd"
const RESIDENTS_SCRIPT := "res://scripts/world/interior/apartment_residents.gd"
const SWITCH_SCRIPT := "res://scripts/world/interior/light_switch.gd"
## Item-space bed / couch poses per scene, measured once from the mesh.
static var _pose_cache: Dictionary = {}


func _capture_apartment_props() -> void:
	_apt_props.clear()
	if not lock_entry_doors or Engine.is_editor_hint():
		return
	for i in apartment_count():
		_apt_props.append({"beds": [], "seats": [], "stashes": []})
	if _apt_props.is_empty():
		return
	for path: NodePath in furnishing_paths:
		var root := get_node_or_null(path)
		if root != null:
			for item: Node3D in _decor_items(root):
				_capture_item(item)


func _capture_item(item: Node3D) -> void:
	var box := _item_box(item)
	if box.size == Vector3.ZERO:
		return
	var apt := _apartment_at_local(Vector3(box.get_center().x, box.position.y + 0.1, box.get_center().z))
	if apt < 0:
		return
	var props: Dictionary = _apt_props[apt]
	var file := (item.scene_file_path if item.scene_file_path != "" else String(item.name)).get_file().to_lower()
	var item_xf := _local_xform(item)
	if item.has_method("has_sleep_socket") and bool(item.call("has_sleep_socket")):
		var inv := global_transform.affine_inverse()
		var stand := inv * (item.call("stand_position") as Vector3)
		props["beds"].append({
			"pose": inv * (item.call("sleep_transform") as Transform3D),
			"sides": PackedVector3Array([stand]),
		})
		var under: AABB = item.call("under_bed_zone") if item.has_method("under_bed_zone") else AABB()
		props["stashes"].append(_under_bed_entry(box, item_xf, under, item))
	elif file.contains("bed") and not file.contains("bedside"):
		var bed := _mesh_pose(item, true)
		if not bed.is_empty():
			props["beds"].append(_to_building(bed, item_xf))
			var mattress := (bed["pose"] as Transform3D).origin.y - 0.06
			var zone: AABB = BedZones.zones(_item_space_box(item), mattress)[1]
			props["stashes"].append(_under_bed_entry(box, item_xf, zone, null))
	elif item.has_method("sit_transform"):
		var inv := global_transform.affine_inverse()
		var stand := inv * (item.call("stand_position") as Vector3)
		for s in int(item.get("seat_count")):
			props["seats"].append({"pose": inv * (item.call("sit_transform", s) as Transform3D),
				"sides": PackedVector3Array([stand])})
	elif file.contains("couch") or file.contains("armchair") or file.contains("sofa"):
		var seat := _mesh_pose(item, false)
		if not seat.is_empty():
			props["seats"].append(_to_building(seat, item_xf))
	elif item.get("inventory") == null:
		for word: String in STASH_WORDS:
			if file.contains(word):
				props["stashes"].append({"box": box, "label": STASH_WORDS[word], "fallback": false})
				break


func _to_building(pose: Dictionary, item_xf: Transform3D) -> Dictionary:
	var xf: Transform3D = item_xf * (pose["pose"] as Transform3D)
	xf.basis = xf.basis.orthonormalized()
	var sides := PackedVector3Array()
	for p: Vector3 in pose["sides"]:
		sides.append(item_xf * p)
	return {"pose": xf, "sides": sides}


func _apartment_at_local(local: Vector3) -> int:
	return apartment_at(global_transform * local)


## Mesh bounds of an item in this node's space.
func _item_box(item: Node3D) -> AABB:
	var box := AABB()
	var started := false
	var meshes: Array[Node] = [item]
	meshes.append_array(item.find_children("*", "MeshInstance3D", true, false))
	for node: Node in meshes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or String(mi.name) == "FocusOutline":
			continue
		var part := _local_xform(mi) * mi.mesh.get_aabb()
		box = part if not started else box.merge(part)
		started = true
	return box


## Mesh bounds of an item in its own space.
func _item_space_box(item: Node3D) -> AABB:
	var to_item := _local_xform(item).affine_inverse()
	var box := AABB()
	var started := false
	var meshes: Array[Node] = [item]
	meshes.append_array(item.find_children("*", "MeshInstance3D", true, false))
	for node: Node in meshes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or String(mi.name) == "FocusOutline":
			continue
		var part := to_item * _local_xform(mi) * mi.mesh.get_aabb()
		box = part if not started else box.merge(part)
		started = true
	return box


## The "Under the Bed" stash row: the search volume is the bed's lower zone
## ([BedZones], [param zone] in the bed's own space), turned with the bed.
## [param couch] is a [Couch] bed whose sit / sleep volume shrinks to the top
## zone if this stash is picked ([method _build_stashes]).
static func _under_bed_entry(box: AABB, item_xf: Transform3D, zone: AABB, couch: Node3D) -> Dictionary:
	var entry := {"box": box, "label": "Under the Bed", "fallback": true}
	if zone.size != Vector3.ZERO:
		var scale := item_xf.basis.get_scale().abs()
		entry["zone"] = Transform3D(item_xf.basis.orthonormalized(), item_xf * zone.get_center())
		entry["size"] = zone.size * scale
	if couch != null:
		entry["couch"] = couch
	return entry


## Lying pose on a bed (head toward the taller end, on the mattress) or the
## sitting pose on a couch (back toward the taller side, on the cushion), in
## the item's own space, plus floor points beside it.
func _mesh_pose(item: Node3D, bed: bool) -> Dictionary:
	var key := "%s|%s" % [item.scene_file_path if item.scene_file_path != "" else str(item.get_instance_id()), bed]
	if _pose_cache.has(key):
		return _pose_cache[key]
	var to_item := _local_xform(item).affine_inverse()
	var points := PackedVector3Array()
	var meshes: Array[Node] = [item]
	meshes.append_array(item.find_children("*", "MeshInstance3D", true, false))
	for node: Node in meshes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or String(mi.name) == "FocusOutline":
			continue
		var xf := to_item * _local_xform(mi)
		for s in mi.mesh.get_surface_count():
			var verts: PackedVector3Array = mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
			for v: Vector3 in verts:
				points.append(xf * v)
	var pose := _bed_pose(points) if bed else _seat_pose(points)
	_pose_cache[key] = pose
	return pose


static func _bounds(points: PackedVector3Array) -> AABB:
	var box := AABB(points[0], Vector3.ZERO)
	for p: Vector3 in points:
		box = box.expand(p)
	return box


static func _bed_pose(points: PackedVector3Array) -> Dictionary:
	if points.size() < 8:
		return {}
	var box := _bounds(points)
	var along := Vector3.RIGHT if box.size.x >= box.size.z else Vector3.BACK
	var across := Vector3.BACK if along == Vector3.RIGHT else Vector3.RIGHT
	var length := box.size.dot(along)
	var width := box.size.dot(across)
	var start := box.position.dot(along)
	var side_start := box.position.dot(across)
	var top_low := -INF
	var top_high := -INF
	var mattress := -INF
	for p: Vector3 in points:
		var t := (p.dot(along) - start) / length
		var u := (p.dot(across) - side_start) / maxf(width, 0.01)
		if t < 0.15:
			top_low = maxf(top_low, p.y)
		elif t > 0.85:
			top_high = maxf(top_high, p.y)
		elif t > 0.35 and t < 0.65 and u > 0.2 and u < 0.8:
			mattress = maxf(mattress, p.y)
	if mattress == -INF:
		mattress = box.position.y + box.size.y * 0.5
	var to_head := along * (-1.0 if top_low >= top_high else 1.0)
	var center := box.get_center()
	var origin := center + to_head * (length * 0.5 - 1.0)
	origin.y = mattress + 0.06
	var floor_y := box.position.y
	var sides := PackedVector3Array()
	for sgn: float in [1.0, -1.0]:
		var p := center + across * sgn * (width * 0.5 + 0.45)
		sides.append(Vector3(p.x, floor_y, p.z))
	var foot := center - to_head * (length * 0.5 + 0.45)
	sides.append(Vector3(foot.x, floor_y, foot.z))
	return {"pose": Transform3D(Basis(Vector3.UP, atan2(-to_head.x, -to_head.z)), origin),
		"sides": sides}


static func _seat_pose(points: PackedVector3Array) -> Dictionary:
	if points.size() < 8:
		return {}
	var box := _bounds(points)
	var depth_axis := Vector3.BACK if box.size.x >= box.size.z else Vector3.RIGHT
	var width_axis := Vector3.RIGHT if depth_axis == Vector3.BACK else Vector3.BACK
	var depth := box.size.dot(depth_axis)
	var width := box.size.dot(width_axis)
	var start := box.position.dot(depth_axis)
	var side_start := box.position.dot(width_axis)
	var back_low := -INF
	var back_high := -INF
	for p: Vector3 in points:
		var t := (p.dot(depth_axis) - start) / depth
		if t < 0.25:
			back_low = maxf(back_low, p.y)
		elif t > 0.75:
			back_high = maxf(back_high, p.y)
	var front := depth_axis * (1.0 if back_low >= back_high else -1.0)
	var seat := -INF
	for p: Vector3 in points:
		var t := (p.dot(depth_axis) - start) / depth
		var u := (p.dot(width_axis) - side_start) / maxf(width, 0.01)
		var toward_front := t if front == depth_axis else 1.0 - t
		if toward_front > 0.45 and toward_front < 0.9 and u > 0.25 and u < 0.75:
			seat = maxf(seat, p.y)
	if seat == -INF:
		seat = box.position.y + box.size.y * 0.4
	var center := box.get_center()
	var origin := center + front * depth * 0.1
	origin.y = seat
	var stand := center + front * (depth * 0.5 + 0.55)
	stand.y = box.position.y
	return {"pose": Transform3D(Basis(Vector3.UP, atan2(-front.x, -front.z)), origin),
		"sides": PackedVector3Array([stand])}


## Searchable furniture in every flat: sideboards, cabinets, shelving, or the
## space under the bed when there is nothing else. Built on every peer in the
## same order so their shared inventories line up.
func _build_stashes() -> void:
	if _apt_props.is_empty() or _generated == null:
		return
	var stash_script := load(STASH_SCRIPT) as GDScript
	var holder := Node3D.new()
	holder.name = "Stashes"
	_generated.add_child(holder)
	for apt in _apt_props.size():
		var picked: Array = []
		for entry: Dictionary in _apt_props[apt]["stashes"]:
			if not entry["fallback"] and picked.size() < STASHES_PER_FLAT:
				picked.append(entry)
		if picked.is_empty():
			for entry: Dictionary in _apt_props[apt]["stashes"]:
				if entry["fallback"]:
					picked.append(entry)
					break
		for n in picked.size():
			var stash: Node3D = stash_script.new()
			stash.name = "Stash%d_%d" % [apt, n]
			holder.add_child(stash)
			var entry: Dictionary = picked[n]
			if entry.has("zone"):
				# Under the bed: the lower zone only; a Couch bed keeps the top.
				stash.call("setup_zone", entry["zone"], entry["size"], entry["label"], apt)
				var couch: Variant = entry.get("couch")
				if is_instance_valid(couch) and couch is Node and (couch as Node).has_method(&"take_under_bed_zone"):
					(couch as Node).call(&"take_under_bed_zone")
			else:
				stash.call("setup", entry["box"], entry["label"], apt)


## Runs before the furniture enters the tree. Changing a mesh's layers after
## lights have paired with it leaves stale pairs in the renderer, which crash
## the game when the mesh is freed.
## Furniture and decor go on their storey's layer and their lamps light that
## storey plus layer 1; a hand-built shell's floors and ceilings go inside too.
## Any other light under this node (a forecourt, a sign) is an outside light.
func _assign_inside_layers() -> void:
	var roots := _layer_furnishing()
	_light_lamps()
	var inward := RegEx.create_from_string(SHELL_INWARD_PATTERN)
	for root: Node in _shell_roots():
		for item: Node3D in _decor_items(root):
			if not _shell_inward(item, inward):
				continue
			var meshes: Array[Node] = [item]
			meshes.append_array(item.find_children("*", "GeometryInstance3D", true, false))
			for node: Node in meshes:
				var gi := node as GeometryInstance3D
				if gi != null:
					gi.layers = _storey_layer(_storey_at(_local_xform(item).origin.y))
	for child: Node in get_children():
		if roots.has(child):
			continue
		for node: Node in child.find_children("*", "Light3D", true, false):
			var light := node as Light3D
			if not (light is DirectionalLight3D):
				light.light_cull_mask &= OUTSIDE_LIGHT_MASK


## Furniture and decor meshes onto their storey's layer; returns the roots.
## Runs again in [method _ready] for models props build in their own _ready
## (shelves, switch props): still the frame they entered, before the renderer
## pairs anything; [param only_new] then skips meshes already inside. Meshes
## built later (shelf stock) stay on layer 1.
func _layer_furnishing(only_new: bool = false) -> Array[Node]:
	var roots: Array[Node] = []
	for path: NodePath in furnishing_paths:
		var root := get_node_or_null(path)
		if root == null:
			continue
		roots.append(root)
		for node: Node in root.find_children("*", "GeometryInstance3D", true, false):
			var gi := node as GeometryInstance3D
			if only_new and gi.layers & INTERIOR_MASK != 0:
				continue
			gi.layers = _storey_layer(_storey_at(_local_xform(gi).origin.y))
	return roots


## Lamps under the furniture and decor light their own storey and layer 1.
## Props that build their lamp in [method Node._ready] (switch props, soda
## machines) get theirs when the furnishing settles.
func _light_lamps() -> void:
	for path: NodePath in furnishing_paths:
		var root := get_node_or_null(path)
		if root == null:
			continue
		for node: Node in root.find_children("*", "Light3D", true, false):
			var light := node as Light3D
			if not (light is DirectionalLight3D):
				light.light_cull_mask = inside_lamp_mask(_storey_at(_lamp_floor_y(light, root)))


## Height that picks a lamp's storey: the prop it belongs to stands on the
## floor; a bare light (a ceiling lamp) hangs under its storey's ceiling.
func _lamp_floor_y(light: Light3D, root: Node) -> float:
	var prop: Node3D = null
	var node := light.get_parent()
	while node != null and node != root:
		if node.scene_file_path != "" and node is Node3D:
			prop = node as Node3D
		node = node.get_parent()
	if prop != null:
		return _local_xform(prop).origin.y
	return _local_xform(light).origin.y - 1.0


## Hand-built shells: the [member shell_bake_paths], or "Shell" with no layout.
func _shell_roots() -> Array[Node]:
	var out: Array[Node] = []
	for path: NodePath in shell_bake_paths:
		var root := get_node_or_null(path)
		if root != null:
			out.append(root)
	var shell := get_node_or_null(^"Shell")
	if layout == null and shell != null and not out.has(shell):
		out.append(shell)
	return out


## Floors and ceilings only face into the building.
func _shell_inward(item: Node, inward: RegEx) -> bool:
	return inward.search(String(item.name)) != null 		or (item.scene_file_path != "" and inward.search(item.scene_file_path.get_file()) != null)


## Shells with no layout (one open room) still bake, as a single storey.
func _bake_levels() -> int:
	return storey_count() if layout != null else 1


func _storey_at(local_y: float) -> int:
	var levels := maxi(storey_count(), 1)
	var storey_h := (interior_max.y - interior_min.y) / levels
	return clampi(floori((local_y - interior_min.y + 0.2) / storey_h), 0, levels - 1)


## Swaps every static item under [param root] for shared per-storey meshes and
## one collision body. Items without collision get a box when [param boxes].
## [param cull] off (a shell) keeps the result on layer 1 with no visibility
## range, except its floors and ceilings, which go on the storey's layer.
func _bake_furnishing(root: Node3D, boxes: bool, cull: bool = true) -> void:
	var items: Array[Node3D] = []
	for item: Node3D in _decor_items(root):
		if _is_static(item):
			items.append(item)
		elif boxes or item.has_meta(SHOP_FIXTURE):
			# Left live (a shop fixture a bought shop can hide, a scripted
			# piece): still solid, like unbaked decor. A hidden fixture's
			# disabled process takes its box out of the world with it. Shop
			# fixtures under Furniture too (a grocery's ladder).
			_collide(item)
	if items.is_empty():
		return
	var sig := PackedStringArray([scene_file_path, String(get_path_to(root)), str(boxes)])
	for item: Node3D in items:
		sig.append("%s%s" % [item.scene_file_path, _local_xform(item)])
	var key := "|".join(sig).hash()
	if not _baked.has(key):
		_baked[key] = _bake_data(items, boxes, not cull)
	var data: Array = _baked[key]
	for item: Node3D in items:
		var parent := item.get_parent()
		parent.remove_child(item)
		item.queue_free()
		while parent != root and parent.get_child_count() == 0 and parent.scene_file_path == "":
			var up := parent.get_parent()
			up.remove_child(parent)
			parent.queue_free()
			parent = up
	var baked := Node3D.new()
	baked.name = "Baked"
	baked.transform = _local_xform(root).affine_inverse()
	root.add_child(baked)
	for group: Dictionary in data:
		var f := int(group["storey"])
		var apt := int(group["apt"])
		var inside := cull or bool(group.get("inward", false))
		var part := "Fixtures" if apt == FIXTURE_APT else "Halls" if apt < 0 else "Flat%d" % apt  # NO_TRANSLATE
		var tag := "Storey%d_%s%s" % [f, part,  # NO_TRANSLATE
			"_Inside" if inside and not cull else ""]
		if group["mesh"] != null:
			var mi := MeshInstance3D.new()
			mi.name = tag
			mi.mesh = group["mesh"]
			mi.layers = _storey_layer(f) if inside else SHARED_LAYER
			if cull:
				PropCuller.scale_range(mi, view_distance)
				mi.visibility_range_end_margin = 4.0
				# Furniture is inside; the shell keeps the building's shadow.
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.set_meta(&"baked_storey", f)
			mi.set_meta(&"baked_apt", apt)
			# What went into it, for checks and a purchase's report.
			mi.set_meta(&"baked_items", group.get("names", PackedStringArray()))
			baked.add_child(mi)
		if (group["shapes"] as Array).is_empty():
			continue
		var body := StaticBody3D.new()
		body.name = tag + "Body"
		body.collision_layer = 1
		body.collision_mask = 0
		body.set_meta(&"baked_apt", apt)
		if apt >= 0:
			body.add_to_group(NpcNav.FLAT_FURNITURE_GROUP)
		baked.add_child(body)
		for entry: Array in group["shapes"]:
			var col := CollisionShape3D.new()
			col.shape = entry[0]
			col.transform = entry[1]
			body.add_child(col)


func _is_static(item: Node3D) -> bool:
	if item.has_meta(SHOP_FIXTURE):
		return false
	var nodes: Array[Node] = [item]
	nodes.append_array(item.find_children("*", "", true, false))
	for node: Node in nodes:
		if node.get_script() != null or node is Light3D or node is AnimationPlayer \
				or node is AudioStreamPlayer3D or node is GPUParticles3D or node is CPUParticles3D \
				or node is RigidBody3D or node is CharacterBody3D or node is Area3D \
				or node is AnimatableBody3D or node is Skeleton3D:
			return false
	return true


## Transform in this node's space from the local chain, so every copy of the
## scene gets bit-identical values wherever it stands in the world.
func _local_xform(node: Node3D) -> Transform3D:
	var xf := node.transform
	var parent := node.get_parent()
	while parent != null and parent != self:
		if parent is Node3D:
			xf = (parent as Node3D).transform * xf
		parent = parent.get_parent()
	return xf


## One group per storey and flat (halls are flat -1), so a bought flat can drop
## its own furniture without touching the neighbours'. A [param shell] also
## splits its inward pieces (floors, ceilings) into their own group.
func _bake_data(items: Array[Node3D], boxes: bool, shell: bool = false) -> Array:
	var inward := RegEx.create_from_string(SHELL_INWARD_PATTERN)
	var keys: Array[Vector3i] = []
	var tools: Array[Dictionary] = []
	var shapes: Array[Array] = []
	var faces: Array[PackedVector3Array] = []
	var names: Array[PackedStringArray] = []
	for item: Node3D in items:
		var item_xf := _local_xform(item)
		var spot := _item_box(item)
		var probe := item_xf.origin
		if spot.size != Vector3.ZERO:
			probe = Vector3(spot.get_center().x, spot.position.y + 0.1, spot.get_center().z)
		var key := Vector3i(_storey_at(item_xf.origin.y),
			_apartment_at_local(probe) if shell else _wipe_apt(item, probe),
			1 if shell and _shell_inward(item, inward) else 0)
		var f := keys.find(key)
		if f < 0:
			f = keys.size()
			keys.append(key)
			tools.append({})
			shapes.append([])
			faces.append(PackedVector3Array())
			names.append(PackedStringArray())
		names[f].append(String(item.name))
		var meshes: Array[Node] = [item]
		meshes.append_array(item.find_children("*", "MeshInstance3D", true, false))
		var box := AABB()
		var started := false
		for node: Node in meshes:
			var mi := node as MeshInstance3D
			if mi == null or mi.mesh == null or not mi.visible:
				continue
			var xf := _local_xform(mi)
			for s in mi.mesh.get_surface_count():
				var mat := mi.get_active_material(s)
				var st: SurfaceTool = tools[f].get(mat)
				if st == null:
					st = SurfaceTool.new()
					st.begin(Mesh.PRIMITIVE_TRIANGLES)
					st.set_material(mat)
					tools[f][mat] = st
				st.append_from(mi.mesh, s, xf)
			var part := (item_xf.affine_inverse() * xf) * mi.mesh.get_aabb()
			box = part if not started else box.merge(part)
			started = true
		var own := item.find_children("*", "CollisionShape3D", true, false)
		var solid := started and blocks_walk(Transform3D(item_xf.basis, Vector3.ZERO) * box)
		if walkable_clutter and started and not solid:
			continue
		for node: Node in own:
			var cs := node as CollisionShape3D
			if cs.shape != null and not cs.disabled:
				shapes[f].append([cs.shape, _local_xform(cs)])
		if own.is_empty() and boxes and solid:
			faces[f].append_array(_box_faces(item_xf, box))
	var out: Array = []
	for f in keys.size():
		var mesh: ArrayMesh = null
		for mat: Variant in tools[f]:
			mesh = (tools[f][mat] as SurfaceTool).commit(mesh)
		if not faces[f].is_empty():
			var soup := ConcavePolygonShape3D.new()
			soup.backface_collision = true
			soup.set_faces(faces[f])
			shapes[f].append([soup, Transform3D.IDENTITY])
		out.append({"storey": keys[f].x, "apt": keys[f].y, "inward": keys[f].z == 1,
			"mesh": mesh, "shapes": shapes[f], "names": names[f]})
	return out


## Only furniture worth walking around collides: beds, couches, wardrobes,
## shelving, tubs. TVs, chairs, boxes, lamps and side tables would leave the
## residents no floor to walk on in the small flats.
func blocks_walk(box: AABB) -> bool:
	var foot := box.size.x * box.size.z
	if not walkable_clutter:
		return box.size.y >= 0.25 and foot >= 0.06
	if box.size.y < 0.7:
		return false
	return foot >= 0.8 or (box.size.y >= 1.4 and foot >= 0.3)


static func _box_faces(xf: Transform3D, box: AABB) -> PackedVector3Array:
	var c: Array[Vector3] = []
	for i in 8:
		c.append(xf * (box.position + box.size * Vector3(i & 1, (i >> 1) & 1, (i >> 2) & 1)))
	var quads := [[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]]
	var out := PackedVector3Array()
	for q: Array in quads:
		out.append_array([c[q[0]], c[q[1]], c[q[2]], c[q[0]], c[q[2]], c[q[3]]])
	return out


## Scene instances and loose meshes under [param root]; plain Node3Ds group.
func _decor_items(root: Node) -> Array[Node3D]:
	var out: Array[Node3D] = []
	for child: Node in root.get_children():
		if not (child is Node3D):
			continue
		if child.scene_file_path != "" or child is MeshInstance3D:
			out.append(child as Node3D)
		else:
			out.append_array(_decor_items(child))
	return out


func _collide(item: Node3D) -> void:
	# A piece that is a body itself (a slot machine, a physics prop), holds
	# one or stands in one (a "Rack" StaticBody3D over its Model) already
	# collides; a static box under a rigid body would fight it.
	if item is PhysicsBody3D or item.get_parent() is PhysicsBody3D \
			or not item.find_children("*", "CollisionObject3D", true, false).is_empty():
		return
	var to_item := item.global_transform.affine_inverse()
	var box := AABB()
	var started := false
	var meshes: Array[Node] = [item]
	meshes.append_array(item.find_children("*", "MeshInstance3D", true, false))
	for node: Node in meshes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var part := (to_item * mi.global_transform) * mi.mesh.get_aabb()
		box = part if not started else box.merge(part)
		started = true
	if not started or not blocks_walk(Transform3D(item.global_basis, Vector3.ZERO) * box):
		return
	var body := StaticBody3D.new()
	body.name = "DecorBody"
	body.collision_layer = 1
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = box.size
	col.shape = shape
	col.position = box.get_center()
	body.add_child(col)
	item.add_child(body)
