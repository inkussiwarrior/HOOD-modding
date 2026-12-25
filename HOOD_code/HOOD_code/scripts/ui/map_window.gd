class_name MapWindow
extends JuicyWindow

## Fullscreen overhead map. The 3D camera lives on [WorldMapRig]; this window
## is the chrome, pins, and WASD / cursor steering. Pins are the places from
## [CompassCatalog] (vendor icons, ATMs, contacts' faces, the household's flats,
## buildings and garages; a green OWNED or yellow EXTORTED tag under a crew
## shop, kept live from [signal Turf.turf_changed], and OWNED under owned
## property, which comes and goes with [signal RealEstate.applied]), the crew as arrows pointing the way they look, and
## quest pins as diamonds. Hover or click an icon for the theme's corner
## brackets and its name. Places that stand within a pin of each other (Tino,
## Zakaria and the HQ ATM) fan out round their spot ([method fan_out]), each
## on a thin leader to where it really is, so every face stays readable and
## hoverable.
##
## A click on open ground drops the player's own marker there (one at a time);
## a click on it takes it away, and so does walking up to it ([constant
## MARKER_ARRIVE_M]). Every player in the session sees every marker
## ([method UIManager.share_map_marker]: the host relays them and hands late
## joiners the lot), each in its owner's colour ([method marker_color], the
## ping colour). A marker shows on the map, the compass and as a world pin
## with its distance: the quest diamond with a white outline ([method
## paint_marker]). Someone else's marker goes when they take it away, reach
## it or leave.
##
## A click on a place pin (shop, ATM, gas station, contact, property) marks
## that place ([PlaceMarks]: local, up to three, kept in settings); a click on
## a marked one takes the mark away. A marked pin wears a halo in the marker
## colour; the place shows on the compass and as a world pin on it until the
## player gets there. On a controller the D-pad hops the cursor from pin to
## pin ([method step_pin]) and A marks.

## Icon radii, px.
const PIN_R := 13.0
const PIN_CONTACT_R := 15.0
const PIN_YOU_R := 14.0
const PIN_QUEST_R := 7.0
const PIN_MARKER_R := 11.0
## A shop pin's OWNED / EXTORTED tag starts this far under the pin's box
## (closed hover brackets reach 2 px past it).
const TAG_DROP := 3.0
## Clear px kept between fanned place pins (their discs, rims included).
const FAN_GAP := 5.0
## Extra fan reach of a pin with a tag under it ([method _fan_radius]).
const TAG_FAN := 6.0
## How fast a pin eases to its fanned spot (1/s, exponential).
const FAN_EASE := 14.0
## Pin kinds that stay exactly on their spot (they never fan out).
const FAN_FIXED: Array[StringName] = [&"player", &"quest", &"marker"]

## A marker's fill is its owner's colour ([method marker_color]); the white
## outline keeps it from reading as a quest pin (yellow on the map and
## compass, white in the world).
const MARKER_OUTLINE := Color(1.0, 1.0, 1.0)
const MARKER_ID := &"map_marker"
## Ground distance (m) at which the marker counts as reached and clears.
const MARKER_ARRIVE_M := 8.0
## After the map closes, how long the floor guard still watches a body that
## has not stood on its floor again ([method Player.guard_floor]).
const FLOOR_GUARD_LINGER := 3.0
## A press that moves less than this (px) before release is a click, not a pan.
const CLICK_PX := 6.0
## Seconds between owned-car pin moves while the map is open ([method refresh_car_pins]).
const CAR_REFRESH := 0.25
## Surfaces looked at under a click (roof, storeys, furniture tops, street,
## ...), top down; the scan stops at the first floor at or below the
## player's height, so a tall tower costs rays only down to that level.
const GROUND_SCAN_HITS := 64
## A surface whose normal points at least this far up is a floor; anything
## steeper (a facade, a kerb face, a sign) is a wall.
const FLOOR_NORMAL_Y := 0.7
## A click on a wall looks for the floor this far out from its face (m), on
## the side the map camera sees: the pavement at its foot.
const WALL_STEP_OUT := 0.3
const MAP_HINT := "[WASD] Pan  [WHEEL] Zoom  [LMB] Mark  [RMB] Close"
const MAP_HINT_ON_MARKER := "[WASD] Pan  [WHEEL] Zoom  [LMB] Remove  [RMB] Close"
## The same while the pad drives the cursor: the D-pad hops between pins.
const MAP_HINT_PAD := "[WASD] Pan  [WHEEL] Zoom  [DPAD] Pick  [LMB] Mark  [RMB] Close"
const MAP_HINT_PAD_ON_MARKER := "[WASD] Pan  [WHEEL] Zoom  [DPAD] Pick  [LMB] Remove  [RMB] Close"
## A D-pad hop takes the nearest pin within this angle of the pressed way.
const STEP_CONE := deg_to_rad(60.0)

## Where this player's marker sits (world, on the spot: [method
## WorldWaypointLayer.anchor_spot]); ZERO when there is none.
static var _marker := Vector3.ZERO
## Everyone else's markers in the session: peer id -> world. Filled by the
## host's relay ([method UIManager.share_map_marker]); never this player's own.
static var _peer_markers: Dictionary = {}
## Bumped whenever [member _peer_markers] changes, so an open map re-syncs.
static var _peer_version := 0

@onready var hit_catch: Control = %HitCatch
@onready var pins_layer: Control = %Pins
@onready var tip: PanelContainer = %MapTip
@onready var tip_title: Label = %TipTitle
@onready var tip_body: Label = %TipBody
@onready var close_button: Button = %CloseButton

var _pins: Array[Control] = []
var _hover: Control
## The clicked icon: keeps its brackets and its tip.
var _selected: Control
## Bakes contacts' head pictures for their pins ([ContactPortrait]).
var _portraits: ContactPortrait
var _dragging := false
var _zoom := 1.0
## District tint (Kastel / Harbour / contested) under the pins.
var _territory: Control
var _territory_button: Button
var _show_territory := false
## Territory trim lines: dash, gap (px) and march speed (px/s).
const TRIM_DASH := 14.0
const TRIM_GAP := 9.0
const TRIM_SPEED := 26.0
var _trim_t := 0.0
## Districts that carry a region crest this frame (their caption sits lower).
var _crest_cells := {}
## Where the left button went down on open map, and whether it has moved past
## [constant CLICK_PX] since (then it pans and places nothing).
var _press_at := Vector2.ZERO
var _press_moved := false
## Where the cursor last moved over the open map (map window px), INF until
## it moves and once it leaves the window: edge panning follows the real
## cursor only, so a cursor parked outside the window (or a headless run's
## fixed corner) never drifts the map.
var _edge_mouse := Vector2.INF
var _marker_pin: MapIcon
## Other players' marker pins: peer id -> MapIcon.
var _peer_pins: Dictionary = {}
var _peer_pins_version := -1
var _hint: Label
## Seconds to the next [method refresh_car_pins].
var _car_refresh_left := 0.0
## [member PlaceMarks.version] the pins' marked halos were last synced to.
var _place_version := -1


## The pad cursor pans and drops the marker ([PadNav] stays off).
func pad_cursor() -> bool:
	return true


func _on_ready_configured() -> void:
	_portraits = ContactPortrait.new()
	_portraits.name = "Portraits"
	add_child(_portraits)
	if pins_layer != null:
		pins_layer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tip.visible = false
	tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tip.add_theme_stylebox_override("panel", UITheme.tooltip_style())
	if _panel != null:
		_panel.add_theme_stylebox_override("panel",
			UITheme.flat(Color(UITheme.PANEL, 0.86), UITheme.BORDER, 1, 8, UITheme.RADIUS_WINDOW))
	if hit_catch != null:
		hit_catch.gui_input.connect(_on_map_gui_input)
		hit_catch.mouse_default_cursor_shape = Control.CURSOR_MOVE
	if close_button != null:
		close_button.pressed.connect(close)
	_territory = Control.new()
	_territory.name = "Territory"
	_territory.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_territory.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_territory.visible = false
	_territory.draw.connect(_draw_territory)
	add_child(_territory)
	move_child(_territory, pins_layer.get_index())
	if close_button != null:
		_territory_button = Button.new()
		_territory_button.custom_minimum_size = Vector2(120, 36)
		_territory_button.focus_mode = Control.FOCUS_NONE
		_territory_button.tooltip_text = "Show who holds each district."
		_territory_button.pressed.connect(_toggle_territory)
		close_button.get_parent().add_child(_territory_button)
		close_button.get_parent().move_child(_territory_button, close_button.get_index())
		_sync_territory_button()
	_hint = get_node_or_null(^"Panel/Margin/Row/Hint") as Label
	_sync_hint()
	if Net != null and not Net.session_ended.is_connected(_on_session_ended):
		Net.session_ended.connect(_on_session_ended)
	if Pad != null and not Pad.cursor_changed.is_connected(_on_pad_cursor):
		Pad.cursor_changed.connect(_on_pad_cursor)
	set_process(false)
	set_process_input(false)


func _toggle_territory() -> void:
	_show_territory = not _show_territory
	Sfx.play_ui(&"ui_click", -14.0)
	_sync_territory_button()


func _sync_territory_button() -> void:
	if _territory_button != null:
		_territory_button.text = "TERRITORY  ON" if _show_territory else "TERRITORY  OFF"
	if _territory != null:
		_territory.visible = _show_territory and is_open
		_territory.queue_redraw()


## Neighbouring districts held by the same side merge into one region: one
## tinted fill, one marching trim line round the outside, and the owner's
## crest in the middle. Each district keeps its name and Kastel share.
func _draw_territory() -> void:
	var rig := WorldMapRig.current
	if rig == null or not rig.is_active():
		return
	_crest_cells.clear()
	var font := UITheme.font_title()
	var box := _territory.size
	var cells := {}
	for row: Dictionary in TurfCatalog.districts():
		cells[Vector2i(int(row["col"]), int(row["row"]))] = row
	var points := {}
	for cell: Vector2i in cells:
		for corner: Vector2i in [cell, cell + Vector2i(1, 0), cell + Vector2i(1, 1), cell + Vector2i(0, 1)]:
			if not points.has(corner):
				points[corner] = rig.world_to_screen(_grid_point(corner), box)
	for region: Dictionary in territory_regions():
		var side: StringName = region["control"]
		var color := TurfCatalog.control_color(side)
		var members: Array = region["cells"]
		var ok := true
		for cell: Vector2i in members:
			var poly := _cell_poly(cell, points)
			if poly.is_empty():
				ok = false
				continue
			_territory.draw_colored_polygon(poly, Color(color, 0.2))
		if not ok:
			continue
		for loop: PackedVector2Array in _region_loops(members, points):
			_draw_trim(loop, color)
		_draw_region_crest(region, points, color, font)
	for cell: Vector2i in cells:
		var poly := _cell_poly(cell, points)
		if poly.is_empty():
			continue
		var row: Dictionary = cells[cell]
		var id := StringName(row["id"])
		var mid := (poly[0] + poly[1] + poly[2] + poly[3]) * 0.25
		var caption := "%s  %d%%" % [String(row["name"]).to_upper(), roundi(Turf.share(id) * 100.0)]
		var lift := 0.0
		if _crest_cells.has(cell):
			lift = _crest_size(poly) * 0.5 + 28.0
		_caption(font, mid + Vector2(0.0, lift), caption, 13, TurfCatalog.control_color(Turf.control(id)))


## Regions of same-side neighbouring districts: [{control, cells: [Vector2i]}].
static func territory_regions() -> Array[Dictionary]:
	var side_of := {}
	for row: Dictionary in TurfCatalog.districts():
		side_of[Vector2i(int(row["col"]), int(row["row"]))] = Turf.control(StringName(row["id"]))
	var seen := {}
	var out: Array[Dictionary] = []
	for start: Vector2i in side_of:
		if seen.has(start):
			continue
		var side: StringName = side_of[start]
		var members: Array[Vector2i] = []
		var stack: Array[Vector2i] = [start]
		seen[start] = true
		while not stack.is_empty():
			var cell: Vector2i = stack.pop_back()
			members.append(cell)
			for step: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var next := cell + step
				if side_of.has(next) and not seen.has(next) and side_of[next] == side:
					seen[next] = true
					stack.append(next)
		out.append({"control": side, "cells": members})
	return out


## Grid corner (column line, row line) on the ground. Each row line sits at
## the floor of the row south of it, so neighbouring cells share corners.
func _grid_point(corner: Vector2i) -> Vector3:
	var floors := TurfCatalog.row_floors()
	var y := floors[clampi(corner.y, 0, floors.size() - 1)]
	return Vector3(TurfCatalog.columns()[corner.x], y, TurfCatalog.rows()[corner.y])


func _cell_poly(cell: Vector2i, points: Dictionary) -> PackedVector2Array:
	var poly := PackedVector2Array()
	for corner: Vector2i in [cell, cell + Vector2i(1, 0), cell + Vector2i(1, 1), cell + Vector2i(0, 1)]:
		var at: Vector2 = points.get(corner, Vector2(-1, -1))
		if at == Vector2(-1, -1):
			return PackedVector2Array()
		poly.append(at)
	return poly


## Outer edges of a region chained into closed screen-space loops (clockwise).
func _region_loops(members: Array, points: Dictionary) -> Array[PackedVector2Array]:
	var inside := {}
	for cell: Vector2i in members:
		inside[cell] = true
	# Edge start corner -> end corner, only where the neighbour is outside.
	var edges := {}
	for cell: Vector2i in members:
		var nw := cell
		var ne := cell + Vector2i(1, 0)
		var se := cell + Vector2i(1, 1)
		var sw := cell + Vector2i(0, 1)
		for row: Array in [[Vector2i.UP, nw, ne], [Vector2i.RIGHT, ne, se],
				[Vector2i.DOWN, se, sw], [Vector2i.LEFT, sw, nw]]:
			if inside.has(cell + (row[0] as Vector2i)):
				continue
			var from: Vector2i = row[1]
			if not edges.has(from):
				edges[from] = []
			(edges[from] as Array).append(row[2])
	var loops: Array[PackedVector2Array] = []
	while not edges.is_empty():
		var start: Vector2i = edges.keys()[0]
		var loop := PackedVector2Array()
		var at := start
		var guard := 0
		while edges.has(at) and guard < 256:
			guard += 1
			loop.append(points[at])
			var outs: Array = edges[at]
			var next: Vector2i = outs.pop_back()
			if outs.is_empty():
				edges.erase(at)
			at = next
			if at == start:
				break
		loop.append(points[at])
		loops.append(loop)
	return loops


## Faint base line plus bright dashes that march round the region.
func _draw_trim(loop: PackedVector2Array, color: Color) -> void:
	if loop.size() < 2:
		return
	_territory.draw_polyline(loop, Color(color, 0.35), 2.0, true)
	var period := TRIM_DASH + TRIM_GAP
	var phase := _trim_t * TRIM_SPEED
	var walked := 0.0
	for i in loop.size() - 1:
		var a := loop[i]
		var b := loop[i + 1]
		var length := a.distance_to(b)
		if length < 0.5:
			continue
		var dir := (b - a) / length
		# First dash start on this edge (edge-local), so dashes run on across corners.
		var d := fposmod(phase - walked, period) - period
		while d < length:
			var d0 := maxf(d, 0.0)
			var d1 := minf(d + TRIM_DASH, length)
			if d1 > d0:
				_territory.draw_line(a + dir * d0, a + dir * d1, Color(color, 0.95), 3.0, true)
			d += period
		walked += length


func _draw_region_crest(region: Dictionary, points: Dictionary, color: Color, font: Font) -> void:
	var members: Array = region["cells"]
	var side: StringName = region["control"]
	# Crest goes in the member closest to the region's middle.
	var middle := Vector2.ZERO
	for cell: Vector2i in members:
		middle += Vector2(cell) + Vector2(0.5, 0.5)
	middle /= float(members.size())
	var best: Vector2i = members[0]
	for cell: Vector2i in members:
		if (Vector2(cell) + Vector2(0.5, 0.5)).distance_to(middle) \
				< (Vector2(best) + Vector2(0.5, 0.5)).distance_to(middle):
			best = cell
	_crest_cells[best] = true
	var poly := _cell_poly(best, points)
	if poly.is_empty():
		return
	var mid := (poly[0] + poly[1] + poly[2] + poly[3]) * 0.25
	var s := _crest_size(poly)
	var at := mid - Vector2(0.0, s * 0.35)
	if side == TurfCatalog.NEUTRAL:
		_caption(font, at + Vector2(0.0, s * 0.2), "CONTESTED", 15, color)
		return
	GangEmblem.paint(_territory, side, at, s, color)
	_caption(font, at + Vector2(0.0, s * 0.5 + 18.0),
		"KASTEL" if side == TurfCatalog.KASTEL else "HARBOUR", 16, color)


func _crest_size(poly: PackedVector2Array) -> float:
	var span := minf(poly[0].distance_to(poly[1]), poly[1].distance_to(poly[2]))
	return clampf(span * 0.3, 22.0, 64.0)


func _caption(font: Font, center: Vector2, text: String, font_size: int, color: Color) -> void:
	var sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var pos := center - Vector2(sz.x * 0.5, 0.0)
	_territory.draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 5,
		Color(0, 0, 0, 0.9))
	_territory.draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


func _on_before_open() -> void:
	_dragging = false
	_edge_mouse = Vector2.INF
	_hover = null
	var rig := WorldMapRig.current
	var focus := _focus_point()
	# The camera leaves the body: the floor it stands on stays (see
	# [method Player.guard_floor]).
	var me := _local_player()
	if me != null:
		me.guard_floor(true)
	if rig != null:
		rig.activate(focus)
		_zoom = _height_to_zoom(rig.height())
	_rebuild_pins()
	_territory.visible = _show_territory
	if QuestLog != null and QuestLog.has_signal("quests_changed") \
			and not QuestLog.quests_changed.is_connected(_rebuild_pins):
		QuestLog.quests_changed.connect(_rebuild_pins)
	if Turf != null and not Turf.turf_changed.is_connected(refresh_shop_tags):
		Turf.turf_changed.connect(refresh_shop_tags)
	if RealEstate != null and not RealEstate.applied.is_connected(refresh_property_pins):
		RealEstate.applied.connect(refresh_property_pins)
	set_process(true)
	set_process_input(true)


func _on_before_close() -> void:
	set_process(false)
	set_process_input(false)
	_dragging = false
	_hide_tip()
	_territory.visible = false
	if QuestLog != null and QuestLog.has_signal("quests_changed") \
			and QuestLog.quests_changed.is_connected(_rebuild_pins):
		QuestLog.quests_changed.disconnect(_rebuild_pins)
	if Turf != null and Turf.turf_changed.is_connected(refresh_shop_tags):
		Turf.turf_changed.disconnect(refresh_shop_tags)
	if RealEstate != null and RealEstate.applied.is_connected(refresh_property_pins):
		RealEstate.applied.disconnect(refresh_property_pins)
	var rig := WorldMapRig.current
	if rig != null:
		rig.deactivate()
	var me := _local_player()
	if me != null:
		me.guard_floor(false, FLOOR_GUARD_LINGER)


func _process(delta: float) -> void:
	if not is_open:
		return
	var rig := WorldMapRig.current
	if rig == null or not rig.is_active():
		return
	var pan := _wasd_dir() + _edge_dir()
	rig.tick(delta, pan)
	_zoom = _height_to_zoom(rig.height())
	if has_marker() != (_marker_pin != null) \
			or (_marker_pin != null and _marker_pin.get_meta(&"world", Vector3.ZERO) != _marker):
		_sync_marker_pin()
	if _peer_pins_version != _peer_version:
		_sync_peer_pins()
	if _place_version != PlaceMarks.version:
		_sync_place_marks()
	_car_refresh_left -= delta
	if _car_refresh_left <= 0.0:
		_car_refresh_left = CAR_REFRESH
		refresh_car_pins()
	_update_pin_positions(delta)
	if _territory.visible:
		_trim_t += delta
		_territory.queue_redraw()
	if _hover != null and is_instance_valid(_hover) and _hover.visible:
		_place_tip()
	elif _selected != null and is_instance_valid(_selected) and _selected.visible:
		_show_tip(_selected)
		_place_tip(_selected)
	else:
		_hide_tip()


func _wasd_dir() -> Vector2:
	# The controller's left stick is the cursor here: it pans at the edges.
	if Pad.cursor_active():
		return Vector2.ZERO
	var stick := Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back")
	# W = screen-up = world -Z. A/D = world X.
	return Vector2(stick.x, stick.y)


func _edge_dir() -> Vector2:
	var rig := WorldMapRig.current
	if rig == null or _dragging:
		return Vector2.ZERO
	var box := get_viewport_rect().size
	if box.x < 8.0 or box.y < 8.0:
		return Vector2.ZERO
	if _edge_mouse == Vector2.INF:
		return Vector2.ZERO
	var mouse := _edge_mouse
	var m := rig.edge_pan_margin
	var dir := Vector2.ZERO
	if mouse.x <= m:
		dir.x -= 1.0
	elif mouse.x >= box.x - m:
		dir.x += 1.0
	if mouse.y <= m:
		dir.y -= 1.0
	elif mouse.y >= box.y - m:
		dir.y += 1.0
	return dir * rig.edge_pan_speed


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_MOUSE_EXIT:
		_edge_mouse = Vector2.INF


func _input(event: InputEvent) -> void:
	if not is_open:
		return
	var button := event as InputEventJoypadButton
	if button != null and Pad != null and Pad.cursor_active() and button.button_index in [
			JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]:
		if button.pressed:
			step_pin(Vector2(PadNav._dpad_dir(button.button_index)), Pad.cursor_position())
		get_viewport().set_input_as_handled()
		return
	var mouse := event as InputEventMouseButton
	if mouse != null:
		if mouse.button_index == MOUSE_BUTTON_RIGHT and mouse.pressed:
			close()
			get_viewport().set_input_as_handled()
			return
		if mouse.button_index == MOUSE_BUTTON_LEFT and not mouse.pressed:
			var clicked := _dragging and not _press_moved \
				and mouse.position.distance_to(_press_at) <= CLICK_PX
			_dragging = false
			if clicked:
				click_map(mouse.position)
		if mouse.button_index == MOUSE_BUTTON_WHEEL_UP and mouse.pressed:
			_zoom_step(true)
			get_viewport().set_input_as_handled()
		elif mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN and mouse.pressed:
			_zoom_step(false)
			get_viewport().set_input_as_handled()
	var motion := event as InputEventMouseMotion
	if motion != null:
		_edge_mouse = motion.position
	if motion != null and _dragging:
		if motion.position.distance_to(_press_at) > CLICK_PX:
			_press_moved = true
		var rig := WorldMapRig.current
		if rig != null:
			var world := rig.screen_delta_to_world(motion.relative, get_viewport_rect().size)
			rig.pan_world(-world, true)
		get_viewport().set_input_as_handled()


func _on_map_gui_input(event: InputEvent) -> void:
	if not is_open:
		return
	var mouse := event as InputEventMouseButton
	if mouse != null:
		if mouse.button_index == MOUSE_BUTTON_RIGHT and mouse.pressed:
			close()
			accept_event()
			return
		if mouse.button_index == MOUSE_BUTTON_LEFT and mouse.pressed:
			_dragging = true
			_press_at = mouse.position
			_press_moved = false
			select_pin(null)
			accept_event()


func _zoom_step(inward: bool) -> void:
	var rig := WorldMapRig.current
	if rig == null:
		return
	rig.zoom_by(rig.zoom_step if inward else 1.0 / rig.zoom_step)
	_zoom = _height_to_zoom(rig.height())


func _height_to_zoom(height: float) -> float:
	var rig := WorldMapRig.current
	if rig == null:
		return 1.0
	var lo := minf(rig.zoom_min, rig.zoom_max)
	var hi := maxf(rig.zoom_min, rig.zoom_max)
	var t := inverse_lerp(hi, lo, clampf(height, lo, hi))
	return lerpf(1.0, 4.0, t)


func _focus_point() -> Vector3:
	var player := _local_player()
	if player != null:
		if player.has_method(&"view_position"):
			return player.view_position()
		return player.global_position
	var rig := WorldMapRig.current
	if rig != null:
		var c := (rig.bounds_min + rig.bounds_max) * 0.5
		return Vector3(c.x, 0.0, c.y)
	return Vector3.ZERO


func _local_player() -> Player:
	if not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and player.is_local:
			return player
	return null


func _rebuild_pins() -> void:
	for pin: Control in _pins:
		if is_instance_valid(pin):
			pin.queue_free()
	_pins.clear()
	_hover = null
	_selected = null
	_marker_pin = null
	_peer_pins.clear()
	_peer_pins_version = -1
	_sync_hint()
	if not is_inside_tree() or pins_layer == null:
		return
	_car_refresh_left = CAR_REFRESH
	for mark: Dictionary in CompassCatalog.places(get_tree()):
		var kind := StringName(mark.get("kind", &""))
		var r := PIN_CONTACT_R if kind == &"contact" else PIN_R
		# An owned car's pin moves with it a few times a second, not every
		# frame ([method refresh_car_pins]).
		var car := kind == CompassCatalog.OWNED_CAR
		var pin := _make_pin(mark, r, String(mark.get("title", "")), String(mark.get("body", "")),
			null if car else mark.get("node", null) as Node3D)
		if car:
			pin.set_meta(&"car", mark.get("node"))
		var key := PlaceMarks.key_of(mark)
		if not key.is_empty():
			pin.set_meta(&"place_key", key)
			mark["marked"] = PlaceMarks.is_marked(key)
		if mark.get("node", null) == null or car:
			pin.set_meta(&"world", mark.get("world", Vector3.ZERO))
		_tag_z(pin)
		if kind == &"contact" and mark.get("icon", null) == null:
			_bake_face(pin, StringName(mark.get("id", &"")))
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null:
			continue
		var you := player.is_local
		var title := player.display_name.strip_edges()
		if title.is_empty():
			title = "Tenant"
		var body := "You"
		if not you:
			body = "Host" if player.peer_id == NetUtil.SERVER_ID else "Client"
		var mark := {"kind": &"player",
			"color": CompassCatalog.PLAYER_COLOR if you else CompassCatalog.PEER_COLOR}
		var pin := _make_pin(mark, PIN_YOU_R if you else PIN_R, title, body, player)
		# You draw on top of everything else.
		if you:
			pin.z_index = 2
	if QuestLog != null:
		for wp: Dictionary in QuestLog.active_waypoints():
			var mark := {"kind": &"quest", "color": wp.get("color", Color(0.96, 0.82, 0.18))}
			# A pin led to a way in ([EntranceRouter]) shows there and on the
			# target itself.
			var routed := wp.has("target")
			var pin := _make_pin(mark, PIN_QUEST_R, String(wp.get("label", "Objective")),
				"Way in" if routed else "Quest", null)
			pin.set_meta(&"world", wp.get("world", Vector3.ZERO))
			pin.z_index = 1
			if routed:
				var goal := _make_pin(mark.duplicate(), PIN_QUEST_R, String(wp.get("label", "Objective")), "Quest", null)
				goal.set_meta(&"world", wp["target"])
				goal.z_index = 1
	_sync_marker_pin()
	_sync_peer_pins()
	_place_version = PlaceMarks.version
	_update_pin_positions()


## Re-reads each shop pin's OWNED / EXTORTED tag ([method
## CompassCatalog.shop_tag]) while the map is open: a shop extorted, bought or
## taken back (here or on another peer, through the host's Turf sync) changes
## its tag without a rebuild, so hover and selection stay.
func refresh_shop_tags() -> void:
	for pin: Control in _pins:
		var icon := pin as MapIcon
		if icon == null or not is_instance_valid(icon) or not icon.mark.has("shop"):
			continue
		var tag := CompassCatalog.shop_tag(StringName(icon.mark["shop"]))
		if tag == StringName(icon.mark.get("tag", &"")):
			continue
		icon.mark["tag"] = tag
		_tag_z(icon)
		icon.queue_redraw()


## Rebuilds the pins while the map is open when the household's owned property
## changed (a purchase here or on another peer: [signal RealEstate.applied]
## follows every state sync, so it only rebuilds when the set differs).
func refresh_property_pins() -> void:
	if not is_open:
		return
	var shown: Array[StringName] = []
	for pin: Control in _pins:
		var icon := pin as MapIcon
		if icon != null and is_instance_valid(icon) \
				and StringName(icon.mark.get("kind", &"")) == CompassCatalog.PROPERTY:
			shown.append(StringName(icon.mark.get("id", &"")))
	var want: Array[StringName] = []
	for id: StringName in CompassCatalog.owned_property_ids():
		if RealEstate.entrance_position(id) != Vector3.ZERO:
			want.append(id)
	if shown != want:
		_rebuild_pins()


## Owned-car pins while the map is open, every [constant CAR_REFRESH] s: each
## moves to where its car is now; a car sold, wrecked, freed (lost) or no
## longer owned loses its pin; a car bought meanwhile (here or by a
## crewmate) rebuilds the pins. Smoke `_test_owned_car_pins`.
func refresh_car_pins() -> void:
	if not is_open or not is_inside_tree():
		return
	var want: Dictionary = {}
	for mark: Dictionary in CompassCatalog.owned_car_marks(get_tree()):
		want[mark["node"]] = mark
	var shown := 0
	for pin: Control in _pins.duplicate():
		if not is_instance_valid(pin) or not pin.has_meta(&"car"):
			continue
		var tracked: Variant = pin.get_meta(&"car")
		if not is_instance_valid(tracked) or not want.has(tracked):
			_drop_pin(pin as MapIcon)
			continue
		shown += 1
		var mark: Dictionary = want[tracked]
		pin.set_meta(&"world", mark["world"])
		var icon := pin as MapIcon
		if icon != null and icon.mark.get("color") != mark["color"]:
			icon.mark = mark
			icon.set_meta(&"body", mark["body"])
			icon.queue_redraw()
	if shown != want.size():
		_rebuild_pins()


## A tag hangs past its pin's box: a tagged pin draws over a neighbour's disc
## (the shop's own ATM covered "ED").
func _tag_z(pin: Control) -> void:
	var icon := pin as MapIcon
	if icon != null and (icon.mark.has("shop") or icon.mark.has("property")):
		icon.z_index = 1 if StringName(icon.mark.get("tag", &"")) != &"" else 0


## One map icon: the place's icon ([method CompassCatalog.paint_poi]) in a hit
## box, with the theme's corner brackets ([Juicy.HoverBrackets]) that close in
## on hover and stay while it is selected (click).
func _make_pin(mark: Dictionary, r: float, title: String, body: String, follow: Node3D) -> MapIcon:
	var pin := MapIcon.new()
	pin.mark = mark
	pin.radius = r
	pin.custom_minimum_size = Vector2.ONE * (r * 2.0 + 8.0)
	pin.size = pin.custom_minimum_size
	pin.set_meta(&"follow", follow)
	pin.set_meta(&"title", title)
	pin.set_meta(&"body", body)
	pin.mouse_entered.connect(_on_pin_hover.bind(pin))
	pin.mouse_exited.connect(_on_pin_unhover.bind(pin))
	pin.gui_input.connect(_on_pin_input.bind(pin))
	pins_layer.add_child(pin)
	_pins.append(pin)
	return pin


## A contact's head picture, baked once ([ContactPortrait]) and stamped on its pin.
func _bake_face(pin: MapIcon, contact: StringName) -> void:
	if _portraits == null:
		return
	var tex: Texture2D = await _portraits.bake(ContactCatalog.model_path(contact))
	if tex != null and is_instance_valid(pin):
		pin.mark["icon"] = tex
		pin.queue_redraw()


## Puts every pin on its spot; places close together fan out ([method
## fan_out]), easing there over [param delta] (a negative one snaps).
func _update_pin_positions(delta: float = -1.0) -> void:
	var rig := WorldMapRig.current
	var box := get_viewport_rect().size
	var fanned: Array[MapIcon] = []
	var anchors := PackedVector2Array()
	var radii := PackedFloat32Array()
	for pin: Control in _pins:
		if not is_instance_valid(pin):
			continue
		# The followed body can be freed (or out of the tree: streamed away on a
		# client) while the map is open: a cast of a freed object and a global
		# transform off the tree were script / engine errors every frame.
		var tracked: Variant = pin.get_meta(&"follow") if pin.has_meta(&"follow") else null
		var follow: Node3D = tracked as Node3D if is_instance_valid(tracked) else null
		var world := pin.get_meta(&"world", Vector3.ZERO) as Vector3
		if follow != null and follow.is_inside_tree():
			if follow.has_method(&"view_position"):
				world = follow.call(&"view_position") as Vector3
			else:
				world = follow.global_position
		elif not pin.has_meta(&"world"):
			pin.visible = false
			continue
		if rig == null or not rig.is_active():
			pin.visible = false
			continue
		var screen := rig.world_to_screen(world, box)
		if screen.x < -24.0 or screen.y < -24.0 \
				or screen.x > box.x + 24.0 or screen.y > box.y + 24.0:
			pin.visible = false
			continue
		var icon := pin as MapIcon
		if icon != null and not icon.visible:
			icon.fan = Vector2.ZERO
		pin.visible = true
		pin.position = screen - pin.size * 0.5
		var player := follow as Player
		if player != null and icon != null:
			icon.heading = _screen_heading(rig, player, world, screen, box)
			pin.queue_redraw()
		if icon != null and not FAN_FIXED.has(StringName(icon.mark.get("kind", &""))):
			icon.anchor = screen
			fanned.append(icon)
			anchors.append(screen)
			radii.append(_fan_radius(icon))
	if fanned.is_empty():
		return
	var spots := fan_out(anchors, radii)
	var k := 1.0 if delta < 0.0 else 1.0 - exp(-FAN_EASE * delta)
	for i in fanned.size():
		var icon := fanned[i]
		var goal := spots[i] - anchors[i]
		var was := icon.fan
		icon.fan = was.lerp(goal, k)
		if icon.fan.distance_squared_to(goal) < 0.01:
			icon.fan = goal
		icon.position = anchors[i] + icon.fan - icon.size * 0.5
		if icon.fan != was:
			icon.queue_redraw()


## How much room [param icon] needs in a fan: its disc, or for a tagged pin
## (OWNED / EXTORTED hang under it) enough that the tag clears a neighbour's
## disc and tag.
func _fan_radius(icon: MapIcon) -> float:
	var tag := StringName(icon.mark.get("tag", &""))
	var r := icon.radius
	if bool(icon.mark.get("marked", false)):
		r += CompassCatalog.MARK_HALO
	if tag == &"":
		return r
	return maxf(r + TAG_FAN, CompassCatalog.tag_width(tag, icon.radius) * 0.5 + 2.0)


## Screen centres for map pins at [param anchors] (their spots) with disc
## [param radii]: a pin alone stays put; pins whose discs would touch (with
## [constant FAN_GAP] between) form a group, and a group sits on a ring round
## its middle, wide enough that neighbours on it clear each other. Groups that
## then touch merge and fan again, so no two discs overlap. Pins keep their
## order round the ring by where they stand, the ring turned so each sits
## nearest its own side (two one above the other stay so); a group all on one
## spot fans flat on top: two side by side, three a triangle, four a square.
static func fan_out(anchors: PackedVector2Array, radii: PackedFloat32Array) -> PackedVector2Array:
	var n := anchors.size()
	var out := anchors.duplicate()
	if n < 2:
		return out
	# Each group: [members, middle, reach (px from middle to its outer rim)].
	var groups: Array = []
	for i in n:
		groups.append([[i], anchors[i], radii[i] + 1.6])
	var merged := true
	while merged:
		merged = false
		for a in groups.size():
			for b in range(a + 1, groups.size()):
				var ga: Array = groups[a]
				var gb: Array = groups[b]
				if (ga[1] as Vector2).distance_to(gb[1]) >= float(ga[2]) + float(gb[2]) + FAN_GAP:
					continue
				var members: Array = (ga[0] as Array) + (gb[0] as Array)
				var middle := Vector2.ZERO
				var widest := 0.0
				for m: int in members:
					middle += anchors[m]
					widest = maxf(widest, radii[m] + 1.6)
				middle /= float(members.size())
				groups[a] = [members, middle, _ring_radius(members.size(), widest) + widest]
				groups.remove_at(b)
				merged = true
				break
			if merged:
				break
	for group: Array in groups:
		var members: Array = group[0]
		var count := members.size()
		if count < 2:
			continue
		var middle: Vector2 = group[1]
		var widest := 0.0
		for m: int in members:
			widest = maxf(widest, radii[m] + 1.6)
		var ring := _ring_radius(count, widest)
		var step := TAU / float(count)
		# Round the ring in the order they stand round the middle, turned to
		# sit closest to where each one is; all on one spot: flat on top.
		var angle := {}
		var standing := false
		for m: int in members:
			var off := anchors[m] - middle
			standing = standing or off.length() > 1.0
			angle[m] = fposmod(off.angle(), TAU) if off.length() > 1.0 else -1.0
		var order: Array = members.duplicate()
		order.sort_custom(func(x: int, y: int) -> bool:
			return angle[x] < angle[y] if not is_equal_approx(angle[x], angle[y]) else x < y)
		var start := -PI * 0.5 - PI / float(count)
		if standing:
			var turn := Vector2.ZERO
			for slot in count:
				var a: float = angle[order[slot]]
				if a >= 0.0:
					turn += Vector2.from_angle(a - step * float(slot))
			start = turn.angle()
		for slot in count:
			out[int(order[slot])] = middle + Vector2.from_angle(start + step * float(slot)) * ring
	return out


## Ring radius that keeps [param count] discs of reach [param widest] apart.
static func _ring_radius(count: int, widest: float) -> float:
	if count < 2:
		return 0.0
	return (widest * 2.0 + FAN_GAP) / (2.0 * sin(PI / float(count)))


## Screen angle (0 = up) of the way [param player] looks, through the map
## camera, so the arrow is right however the map is turned.
func _screen_heading(rig: WorldMapRig, player: Player, world: Vector3, screen: Vector2,
		box: Vector2) -> float:
	var basis := player.camera.global_basis if player.camera != null else player.global_basis
	var fwd := -basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return 0.0
	var ahead := rig.world_to_screen(world + fwd.normalized() * 4.0, box) - screen
	if ahead.length_squared() < 0.01:
		return 0.0
	return atan2(ahead.x, -ahead.y)


func _on_pin_input(event: InputEvent, pin: Control) -> void:
	var click := event as InputEventMouseButton
	if click == null or not click.pressed or click.button_index != MOUSE_BUTTON_LEFT:
		return
	pin.accept_event()
	if pin == _marker_pin:
		clear_marker()
		Sfx.play_ui(&"ui_close", -12.0)
		_sync_marker_pin()
		return
	if pin.has_meta(&"place_key"):
		toggle_place(pin as MapIcon)
	select_pin(pin)


## Marks the place behind [param icon] ([PlaceMarks]), or takes its mark away
## when it has one. A place within [constant PlaceMarks.ARRIVE_M] of the
## player (it would count as reached at once): a deny sound and nothing. True
## when the place is marked afterwards.
func toggle_place(icon: MapIcon) -> bool:
	if icon == null or not icon.has_meta(&"place_key"):
		return false
	var key := String(icon.get_meta(&"place_key"))
	if PlaceMarks.is_marked(key):
		PlaceMarks.remove(key)
		Sfx.play_ui(&"ui_close", -12.0)
	else:
		var player := _local_player()
		if player != null and player.view_position().distance_to(PlaceMarks.anchor_of_mark(icon.mark)) \
				<= PlaceMarks.ARRIVE_M:
			Sfx.play_ui(&"ui_error", -12.0)
			return false
		PlaceMarks.add(icon.mark)
		Sfx.play_ui(&"ui_menu_click", -10.0)
		Juicy.punch(icon, 1.3, 0.3)
	_sync_place_marks()
	return PlaceMarks.is_marked(key)


## Each place pin's halo follows [PlaceMarks] (a mark added, taken away,
## pushed out by a newer one or reached).
func _sync_place_marks() -> void:
	_place_version = PlaceMarks.version
	for pin: Control in _pins:
		var icon := pin as MapIcon
		if icon == null or not is_instance_valid(icon) or not icon.has_meta(&"place_key"):
			continue
		var on := PlaceMarks.is_marked(String(icon.get_meta(&"place_key")))
		if on != bool(icon.mark.get("marked", false)):
			icon.mark["marked"] = on
			icon.queue_redraw()
	_sync_hint()


## D-pad on the map (pad cursor): the cursor hops from [param from] (window
## px) to the nearest pin that way, within [constant STEP_CONE] of
## [param dir], and hovers it. Returns that pin, or null when none lies that way.
func step_pin(dir: Vector2, from: Vector2) -> MapIcon:
	var best: MapIcon = null
	var best_score := INF
	for pin: Control in _pins:
		var icon := pin as MapIcon
		if icon == null or not is_instance_valid(icon) or not icon.visible \
				or StringName(icon.mark.get("kind", &"")) == &"player":
			continue
		var off := Pad.control_point(icon) - from
		var along := off.dot(dir)
		if along < icon.radius * 0.5 or absf(off.angle_to(dir)) > STEP_CONE:
			continue
		# Straight ahead beats nearer but off to the side.
		var score := along + absf(off.cross(dir)) * 2.0
		if score < best_score:
			best_score = score
			best = icon
	if best != null:
		Pad.move_cursor_to(Pad.control_point(best))
	return best


## Selects [param pin] (its brackets stay closed round it); null clears.
func select_pin(pin: Control) -> void:
	if _selected == pin:
		return
	var old := _selected
	_selected = pin
	if old != null and is_instance_valid(old) and old is MapIcon and old != _hover:
		(old as MapIcon).brackets.animate(0.0)
	if pin != null and pin is MapIcon:
		(pin as MapIcon).brackets.animate(1.0)
		Sfx.play_ui(&"ui_menu_click", -14.0)


func _on_pin_hover(pin: Control) -> void:
	_hover = pin
	if pin is MapIcon and StringName((pin as MapIcon).mark.get("kind", &"")) == &"marker":
		pin.set_meta(&"body", _marker_distance_text(pin.get_meta(&"world", Vector3.ZERO) as Vector3))
	_sync_hint()
	_show_tip(pin)
	_place_tip()
	if pin is MapIcon:
		(pin as MapIcon).brackets.animate(1.0)
	Sfx.play_ui(&"ui_menu_hover", -18.0)


func _on_pin_unhover(pin: Control) -> void:
	if pin is MapIcon and pin != _selected:
		(pin as MapIcon).brackets.animate(0.0)
	if _hover == pin:
		_hover = null
		_hide_tip()
		_sync_hint()


func _show_tip(pin: Control) -> void:
	var title := str(pin.get_meta(&"title", ""))
	var body := str(pin.get_meta(&"body", ""))
	if tip.visible and tip_title.text == title and tip_body.text == body:
		return
	tip_title.text = title
	tip_body.text = body
	tip.visible = true
	tip.reset_size()


func _hide_tip() -> void:
	tip.visible = false


## By the mouse, or beside [param pin] (the selected one, nothing hovered).
func _place_tip(pin: Control = null) -> void:
	if not tip.visible:
		return
	var mouse := get_global_mouse_position()
	if pin != null:
		mouse = pin.get_global_rect().end - Vector2(4.0, 10.0)
	var pos := mouse + Vector2(14, 16)
	var vp := get_viewport_rect().size
	var tip_size := tip.size
	if pos.x + tip_size.x > vp.x - 6.0:
		pos.x = mouse.x - tip_size.x - 10.0
	if pos.y + tip_size.y > vp.y - 6.0:
		pos.y = vp.y - tip_size.y - 6.0
	tip.global_position = pos


# --------------------------------------------------------------------------
# Personal marker
# --------------------------------------------------------------------------

static func has_marker() -> bool:
	return _marker != Vector3.ZERO


static func marker_position() -> Vector3:
	return _marker


## Puts the marker at [param at] (world, where its diamond sits), replacing
## any old one, and shares it with the session. ZERO clears it.
static func set_marker(at: Vector3) -> void:
	if at == _marker:
		return
	_marker = at
	if UIManager != null:
		UIManager.share_map_marker(at)


static func clear_marker() -> void:
	set_marker(Vector3.ZERO)


## The colour of [param peer]'s markers: their ping colour ([method
## PingMarker.color_for]), distinct per player for the session.
static func marker_color(peer: int) -> Color:
	return PingMarker.color_for(peer)


## This player's own marker colour.
static func own_marker_color() -> Color:
	return marker_color(Net.local_id() if Net != null else 1)


## [param peer]'s marker as relayed by the host (ZERO takes it away). This
## player's own peer id is ignored: its marker is [member _marker].
static func set_peer_marker(peer: int, at: Vector3) -> void:
	if Net != null and peer == Net.local_id():
		return
	if at == Vector3.ZERO or not at.is_finite():
		if not _peer_markers.has(peer):
			return
		_peer_markers.erase(peer)
	elif _peer_markers.get(peer, Vector3.ZERO) == at:
		return
	else:
		_peer_markers[peer] = at
	_peer_version += 1


static func clear_peer_markers() -> void:
	if _peer_markers.is_empty():
		return
	_peer_markers.clear()
	_peer_version += 1


## Everyone else's markers (peer id -> world), a copy.
static func peer_markers() -> Dictionary:
	return _peer_markers.duplicate()


## Everyone else's markers as pin rows for the compass and the world layer
## (`id`, `peer`, `label` = the owner's name, `world`, `color`, `outline`).
static func peer_marker_waypoints() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for peer: int in _peer_markers:
		out.append({"id": StringName("%s_%d" % [MARKER_ID, peer]), "peer": peer,
			"label": UIManager.player_name(peer) if UIManager != null else "",
			"world": _peer_markers[peer], "color": marker_color(peer), "outline": true})
	return out


## The marker as a pin row for the compass and the world layer (`world`,
## `color`, `outline`), or empty. Reaching it ([constant MARKER_ARRIVE_M] on
## the ground) clears it here, so whoever asks next sees it gone.
static func marker_waypoint() -> Dictionary:
	if _marker == Vector3.ZERO:
		return {}
	var player := UIManager.local_player as Player if UIManager != null else null
	if player != null and is_instance_valid(player) and player.is_inside_tree() \
			and flat_distance(player.view_position(), _marker) <= MARKER_ARRIVE_M:
		clear_marker()
		Sfx.play_ui(&"ui_menu_click", -10.0)
		return {}
	return {"id": MARKER_ID, "label": "", "world": _marker, "color": own_marker_color(), "outline": true}


static func flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## A marker's diamond, shared by the map, the compass and the world pin: a
## black rim, a white outline and a [param fill] (its owner's colour) inside,
## [param r] px from the middle to a tip.
static func paint_marker(ci: CanvasItem, at: Vector2, r: float, fill: Color, alpha: float = 1.0) -> void:
	var outline := maxf(1.5, r * 0.22)
	ci.draw_colored_polygon(_diamond(at, r + outline + 1.6), Color(0.04, 0.04, 0.05, 0.95 * alpha))
	ci.draw_colored_polygon(_diamond(at, r + outline), Color(MARKER_OUTLINE, alpha))
	ci.draw_colored_polygon(_diamond(at, r), Color(fill, alpha))


static func _diamond(at: Vector2, r: float) -> PackedVector2Array:
	return PackedVector2Array([at + Vector2(0.0, -r), at + Vector2(r, 0.0),
		at + Vector2(0.0, r), at + Vector2(-r, 0.0)])


## A click at [param screen] on open map: drops the marker on the ground
## there. Too close to the player (it would count as reached at once) or off
## the world: a deny sound and nothing. True when placed.
func click_map(screen: Vector2) -> bool:
	var at := screen_to_world(screen)
	var player := _local_player()
	if at == Vector3.ZERO or (player != null
			and flat_distance(player.view_position(), at) <= MARKER_ARRIVE_M):
		Sfx.play_ui(&"ui_error", -12.0)
		return false
	set_marker(at)
	Sfx.play_ui(&"ui_menu_click", -10.0)
	_sync_marker_pin()
	if _marker_pin != null:
		_update_pin_positions()
		Juicy.punch(_marker_pin, 1.4, 0.3)
	return true


## The world point under [param screen] (map window px) where a marker
## goes: the floor under the cursor nearest the player's height (the street
## rather than a roof you are not on), lifted like any bare-spot pin. The map
## camera looks down at a slant, so the cursor often meets a facade: then the
## floor at that wall's foot, on the camera's side. ZERO when the map camera
## is not up.
func screen_to_world(screen: Vector2) -> Vector3:
	var rig := WorldMapRig.current
	if rig == null or not rig.is_active() or rig.camera == null or not rig.camera.is_inside_tree():
		return Vector3.ZERO
	var cam := rig.camera
	var source := cam.get_viewport()
	var box := get_viewport_rect().size
	if source == null or box.x < 1.0 or box.y < 1.0:
		return Vector3.ZERO
	var view := source.get_visible_rect().size
	var p := screen * (view / box)
	var from := cam.project_ray_origin(p)
	var dir := cam.project_ray_normal(p)
	var player := _local_player()
	var ref_y := player.view_position().y if player != null else 0.0
	var space := cam.get_world_3d().direct_space_state
	var ground := Vector3.INF
	if space != null:
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + dir * cam.far, 1))
		if not hit.is_empty():
			ground = _floor_near(space, hit["position"] as Vector3, hit["normal"] as Vector3, ref_y)
	if ground == Vector3.INF:
		# Nothing solid under the cursor: the plane at the player's height.
		if absf(dir.y) < 0.0001:
			return Vector3.ZERO
		var t := (ref_y - from.y) / dir.y
		if t <= 0.0:
			return Vector3.ZERO
		ground = from + dir * t
	return WorldWaypointLayer.anchor_spot(ground)


## Every floor straight under [param top] (the first thing the click hit,
## facing [param normal]), and the one whose height is nearest
## [param ref_y]. A wall hit is no floor: the scan starts [constant
## WALL_STEP_OUT] out from its face. Going down, the first floor at or below
## [param ref_y] ends it (every one under it is further). INF when there is
## no floor.
static func _floor_near(space: PhysicsDirectSpaceState3D, top: Vector3, normal: Vector3,
		ref_y: float) -> Vector3:
	var best := Vector3.INF
	var at := top
	if normal.y >= FLOOR_NORMAL_Y:
		best = top
	else:
		var out := Vector3(normal.x, 0.0, normal.z)
		if out.length_squared() > 0.0001:
			at += out.normalized() * WALL_STEP_OUT
	at += Vector3.UP * 0.05
	for i in GROUND_SCAN_HITS:
		var query := PhysicsRayQueryParameters3D.create(at, at + Vector3.DOWN * 400.0, 1)
		query.hit_back_faces = false
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			break
		var floor_at: Vector3 = hit["position"]
		if (hit["normal"] as Vector3).y >= FLOOR_NORMAL_Y:
			if best == Vector3.INF or absf(floor_at.y - ref_y) < absf(best.y - ref_y):
				best = floor_at
			if floor_at.y <= ref_y:
				break
		at = floor_at + Vector3.DOWN * 0.05
	return best


func _sync_marker_pin() -> void:
	if not has_marker():
		if _marker_pin != null:
			if _hover == _marker_pin:
				_hover = null
				_hide_tip()
			if _selected == _marker_pin:
				_selected = null
			_pins.erase(_marker_pin)
			if is_instance_valid(_marker_pin):
				_marker_pin.queue_free()
			_marker_pin = null
		_sync_hint()
		return
	if pins_layer == null or not is_inside_tree():
		return
	if _marker_pin == null or not is_instance_valid(_marker_pin):
		_marker_pin = _make_pin({"kind": &"marker"}, PIN_MARKER_R, "Marker", "", null)
		_marker_pin.z_index = 1
	_marker_pin.mark["color"] = own_marker_color()
	_marker_pin.set_meta(&"world", _marker)
	_marker_pin.set_meta(&"body", _marker_distance_text(_marker))


## One pin per other player's marker, in their colour, titled with their
## name; a click only selects it (it is theirs to take away).
func _sync_peer_pins() -> void:
	_peer_pins_version = _peer_version
	for peer: int in _peer_pins.keys():
		if _peer_markers.has(peer):
			continue
		_drop_pin(_peer_pins[peer] as MapIcon)
		_peer_pins.erase(peer)
	if pins_layer == null or not is_inside_tree():
		return
	for row: Dictionary in peer_marker_waypoints():
		var peer := int(row["peer"])
		var pin := _peer_pins.get(peer, null) as MapIcon
		if pin == null or not is_instance_valid(pin):
			pin = _make_pin({"kind": &"marker"}, PIN_MARKER_R, String(row["label"]), "", null)
			pin.z_index = 1
			_peer_pins[peer] = pin
		pin.mark["color"] = row["color"]
		pin.set_meta(&"title", String(row["label"]))
		pin.set_meta(&"world", row["world"])
		pin.set_meta(&"body", _marker_distance_text(row["world"] as Vector3))
		pin.queue_redraw()


## Takes [param pin] off the map, letting go of its hover / selection.
func _drop_pin(pin: MapIcon) -> void:
	if pin == null:
		return
	if _hover == pin:
		_hover = null
		_hide_tip()
	if _selected == pin:
		_selected = null
	_pins.erase(pin)
	if is_instance_valid(pin):
		pin.queue_free()


func _marker_distance_text(at: Vector3) -> String:
	var player := _local_player()
	if player == null or at == Vector3.ZERO:
		return ""
	return "%dm" % int(round(player.view_position().distance_to(at)))


## The key line in the top bar; [LMB] reads Remove over the marker or a
## marked place. With the pad cursor the D-pad's pin hop joins it.
func _sync_hint() -> void:
	if _hint == null:
		return
	var on_marker := false
	if _hover != null and is_instance_valid(_hover):
		on_marker = (_hover == _marker_pin and _marker_pin != null) \
			or (_hover is MapIcon and bool((_hover as MapIcon).mark.get("marked", false)))
	var pad := Pad != null and Pad.cursor_active()
	if pad:
		InputHints.show_in(_hint, MAP_HINT_PAD_ON_MARKER if on_marker else MAP_HINT_PAD)
	else:
		InputHints.show_in(_hint, MAP_HINT_ON_MARKER if on_marker else MAP_HINT)


func _on_pad_cursor(_on: bool) -> void:
	_sync_hint()


func _on_session_ended(_reason: String) -> void:
	clear_marker()


## A map pin: a place icon ([method CompassCatalog.paint_poi]), a player
## arrow, a quest diamond or the player's marker, with corner brackets for
## hover / selection.
class MapIcon extends Control:
	var mark: Dictionary = {}
	var radius := 11.0
	## Screen angle of a player arrow (0 = up).
	var heading := 0.0
	## Where the place really is on screen, and how far the pin sits off it
	## while fanned out ([method MapWindow.fan_out]).
	var anchor := Vector2.ZERO
	var fan := Vector2.ZERO
	var brackets: Juicy.HoverBrackets

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		brackets = Juicy.HoverBrackets.new()
		brackets.name = "Brackets"
		add_child(brackets)

	## Round hit area: fanned discs sit close, and a box corner would
	## catch the neighbour's hover.
	func _has_point(point: Vector2) -> bool:
		return point.distance_to(size * 0.5) <= radius + 4.0

	func _draw() -> void:
		var at := size * 0.5
		if fan.length() > radius * 0.5:
			_draw_leader(at, at - fan)
		if StringName(mark.get("kind", &"")) == &"marker":
			MapWindow.paint_marker(self, at, radius, mark.get("color", Color.WHITE))
			return
		if StringName(mark.get("kind", &"")) == &"quest":
			var color: Color = mark.get("color", Color.WHITE)
			var r := radius
			draw_colored_polygon(PackedVector2Array([at + Vector2(0, -r - 2), at + Vector2(r + 2, 0),
				at + Vector2(0, r + 2), at + Vector2(-r - 2, 0)]), Color(0.04, 0.04, 0.05, 0.95))
			draw_colored_polygon(PackedVector2Array([at + Vector2(0, -r), at + Vector2(r, 0),
				at + Vector2(0, r), at + Vector2(-r, 0)]), color)
			return
		CompassCatalog.paint_poi(self, mark, at, radius, 1.0, heading)
		# The shop's OWNED / EXTORTED hangs just under the box, clear of the
		# hover brackets' bottom corners.
		CompassCatalog.paint_tag(self, StringName(mark.get("tag", &"")),
			at + Vector2(0.0, size.y * 0.5 + MapWindow.TAG_DROP), radius, 1.0)

	## A fanned pin's thin line in its ring colour back to the dot where the
	## place really is.
	func _draw_leader(at: Vector2, spot: Vector2) -> void:
		var color: Color = mark.get("color", Color.WHITE)
		var rim := CompassCatalog.DISC_RIM
		draw_line(at, spot, rim, 3.5, true)
		draw_line(at, spot, Color(color, 0.9), 1.5, true)
		draw_circle(spot, 3.4, rim)
		draw_circle(spot, 2.2, color)
