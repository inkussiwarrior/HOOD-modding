class_name WorldWaypointLayer
extends Control

## Screen-space quest pins: white diamonds with a black rim, the same mark
## [WorldPrompt] puts on a prop you look at, projected through
## the player camera so they stay visible from anywhere — on target when you
## look at them, clamped to the frame edge when you do not.
##
## Source is [method QuestLog.active_waypoints]. Any quest that sets `waypoint`
## or `waypoints` gets a world mark for free. Map markers ride along: the
## player's own ([method MapWindow.marker_waypoint]: no name, its distance)
## and the crew's ([method MapWindow.peer_marker_waypoints]: the owner's name
## when close or focused), each outlined in its owner's colour ([method
## MapWindow.paint_marker]). Places marked on the map ([PlaceMarks]) show as
## their own icon in the marker halo, with distance and name the same way.
##
## A pin's `world` is exactly where its diamond sits: on the object. Pin
## sources build it with the anchor helpers below ([method anchor_of] for a
## node, [method anchor_person] for someone's feet, [method anchor_spot] for a
## bare floor spot); this layer adds nothing on top.

## Over a person's feet: their chest / shoulders.
const PERSON_LIFT := 1.4
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
## Over a bare floor spot (a socket, a zone, a drop-off yard).
const SPOT_LIFT := 1.0
## A box bigger than this across is scenery, not the thing being pinned.
const ANCHOR_MAX_SPAN := 12.0
## NPC meters (suspicion eye, 911 bubble) float this high over the feet.
const LIFT := 1.55
const MARGIN := 28.0
const PIN := 14.0
## A marked place's icon radius (its halo stays inside [constant PIN] + 4,
## clear of the distance line).
const PLACE_R := 10.0
## Marked places closer than this on screen move apart to it (px).
const PLACE_GAP := 34.0
const NEAR_FADE_M := 3.5
## An objective pin always shows its distance ("64m") right under the
## diamond. Its name ("Grab the printers") only shows under that within this
## range, or while the pin sits near the crosshair.
const CAPTION_NEAR_M := 22.0
const CAPTION_FOCUS_PX := 72.0
## Seconds a caption takes to fade in or out.
const CAPTION_FADE := 0.18
## Pins with the same caption closer than this on screen share one caption.
const CAPTION_CLUSTER_PX := 110.0
const CAPTION_SIZE := 12
## 911 caller pins only show within this range — they are a local warning.
const CALLER_RANGE_M := 60.0
const RING_GAP := 6.0
const RING_WIDTH := 3.0
## Suspicious citizens and cops show an eye meter within this range.
const SUSPICION_RANGE_M := 48.0
const EYE_RADIUS := 13.0
const EYE_CALM := Color(0.96, 0.80, 0.26)
const EYE_LAW := Color(0.38, 0.64, 1.0)
const EYE_HOT := Color(0.93, 0.17, 0.12)
const DOWNED_RED := Color(0.9, 0.16, 0.14)
const REVIVE_GREEN := Color(0.32, 0.86, 0.42)
const DOWNED_RADIUS := 13.0

## Only the NPC eye / 911 meters (while lockpicking: quest pins would clutter
## the lock, but you still need to see who is watching).
var eyes_only := false
## Npc instance id -> last frame its suspicion eye was on screen.
static var _eyes_up: Dictionary = {}
## An eye missing this many frames counts as gone (it plays again next time).
const EYE_GONE_FRAMES := 30
## Seconds between scans of every NPC for a suspicion eye or a 911 call. The
## NPCs found are re-read and projected every frame, so their badges stay
## glued to them; a new one shows up at most this late.
const NPC_SCAN_SECONDS := 0.1
var _pins: Array[Dictionary] = []
var _pulse := 0.0
## Caption key -> current fade (0..1), so captions ease in and out.
var _caption_fade: Dictionary = {}
var _npc_scan_wait := 0.0
## NPCs with an eye or a call at the last scan (may be freed since).
var _watched: Array = []
## The [method QuestLog.active_waypoints] array the rows below came from (it
## is cached there and only replaced when it changes).
var _wp_source: Array[Dictionary] = []
## Per waypoint: world, base colour, label, bare, caption key.
var _wp_rows: Array[Dictionary] = []
## The last frame drew nothing, so an empty frame needs no redraw.
var _drew_empty := true


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	set_process(true)


func _process(delta: float) -> void:
	_pulse += delta
	if not is_visible_in_tree():
		# Scan at once when shown again, and redraw then (the old picture
		# is still on the canvas item).
		_npc_scan_wait = 0.0
		_drew_empty = false
		if not _pins.is_empty():
			_pins = []
			_caption_fade.clear()
		return
	_npc_scan_wait -= delta
	if _npc_scan_wait <= 0.0:
		_npc_scan_wait = NPC_SCAN_SECONDS
		_scan_npcs()
	_pins = _collect()
	_place_captions(delta)
	# Pins pulse, so any pin redraws every frame; nothing on screen twice
	# in a row needs no redraw.
	if _pins.is_empty() and _drew_empty:
		return
	_drew_empty = _pins.is_empty()
	queue_redraw()


## NPCs worth a badge right now (an eye or a 911 call); [method _collect]
## re-checks each one every frame.
func _scan_npcs() -> void:
	_watched.clear()
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var npc := node as Npc
		if npc != null and (npc.suspicion_ratio() > 0.01 or npc.is_calling_police()):
			_watched.append(npc)


## The quest waypoints as pin rows, rebuilt only when QuestLog hands over a
## new list.
func _waypoint_rows() -> Array[Dictionary]:
	var waypoints := QuestLog.active_waypoints()
	if is_same(waypoints, _wp_source):
		return _wp_rows
	_wp_source = waypoints
	_wp_rows = []
	for wp: Dictionary in waypoints:
		var world: Vector3 = wp.get("world", Vector3.ZERO)
		if world == Vector3.ZERO:
			continue
		var color: Color = wp.get("color", QuestLog.WAYPOINT_YELLOW)
		# Objective pins read white like the prop marker; other colours keep
		# their meaning.
		if color.is_equal_approx(QuestLog.WAYPOINT_YELLOW):
			color = WorldPrompt.DIAMOND_COLOR
		_wp_rows.append({
			"world": world,
			"color": color,
			"label": String(wp.get("label", "")),
			"bare": bool(wp.get("bare", false)),
			"key": "%s|%s" % [wp.get("label", ""), Vector3i(world.round())],
		})
	return _wp_rows


func _collect() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not visible or QuestLog == null:
		return out
	var player := UIManager.local_player as Player if UIManager != null else null
	var camera := player.camera if player != null else null
	if camera == null or not is_instance_valid(camera):
		return out
	var box := get_viewport_rect().size
	if box.x < 8.0 or box.y < 8.0:
		return out
	var from := player.view_position()
	if not eyes_only:
		var pulse := 0.82 + 0.18 * sin(_pulse * 3.2)
		for row: Dictionary in _waypoint_rows():
			var world: Vector3 = row["world"]
			var dist := from.distance_to(world)
			var color: Color = row["color"]
			color.a = _alpha(dist) * pulse
			if color.a <= 0.03:
				continue
			var placed := project(camera, world, box, MARGIN)
			out.append({
				"point": placed.get("point", Vector2.ZERO),
				"offscreen": bool(placed.get("offscreen", false)),
				"color": color,
				"label": row["label"],
				"bare": row["bare"],
				"meters": dist,
				"key": row["key"],
			})
		_collect_map_marker(out, camera, box, from, pulse)
		_collect_place_marks(out, camera, box, from)
		_collect_downed(out, camera, box, from)
		_collect_pings(out, camera, box, from)
	# Citizens dialling 911: a red phone bubble plus a progress ring, so you
	# can tell who is calling and from where before the cops show up.
	for node: Variant in _watched:
		if not is_instance_valid(node):
			continue
		var npc := node as Npc
		if npc == null or not npc.is_inside_tree():
			continue
		var suspicion := npc.suspicion_ratio()
		if suspicion > 0.01:
			_collect_eye(out, npc, suspicion, camera, box, from)
			continue
		if not npc.is_calling_police():
			continue
		# Where the body is drawn (interpolated), so the badge does not jitter on it.
		var world := PhysicsUtil.drawn_position(npc) + Vector3.UP * (LIFT + 0.55)
		var dist := from.distance_to(world)
		if dist > CALLER_RANGE_M:
			continue
		var placed := project(camera, world, box, MARGIN)
		var color := Color(0.90, 0.16, 0.14, 0.92 + 0.08 * sin(_pulse * 6.0))
		out.append({
			"point": placed.get("point", Vector2.ZERO),
			"offscreen": bool(placed.get("offscreen", false)),
			"color": color,
			"label": "CALLING 911",
			"meters": dist,
			"ratio": npc.call_ratio(),
			"call": true,
		})
	return out


## Map markers: objective-style pins, so they keep the distance line and the
## edge clamp. The player's own has no name; a crewmate's carries theirs.
func _collect_map_marker(out: Array[Dictionary], camera: Camera3D, box: Vector2, from: Vector3,
		pulse: float) -> void:
	var markers: Array[Dictionary] = []
	var own := MapWindow.marker_waypoint()
	if not own.is_empty():
		markers.append(own)
	markers.append_array(MapWindow.peer_marker_waypoints())
	for marker: Dictionary in markers:
		_collect_one_marker(out, marker, camera, box, from, pulse)


func _collect_one_marker(out: Array[Dictionary], marker: Dictionary, camera: Camera3D, box: Vector2,
		from: Vector3, pulse: float) -> void:
	var world: Vector3 = marker["world"]
	var dist := from.distance_to(world)
	var color: Color = marker["color"]
	color.a = _alpha(dist) * pulse
	var placed := project(camera, world, box, MARGIN)
	out.append({
		"point": placed.get("point", Vector2.ZERO),
		"offscreen": bool(placed.get("offscreen", false)),
		"color": color,
		"label": String(marker.get("label", "")),
		"bare": false,
		"outline": true,
		"meters": dist,
		"key": String(marker["id"]),
	})


## Places marked on the map ([PlaceMarks]): the place's icon in the marker
## halo, on the place, with the distance line and the edge clamp of an
## objective pin and its name when close or focused. Their spots refresh a
## couple of times a second there; only the projection runs every frame.
func _collect_place_marks(out: Array[Dictionary], camera: Camera3D, box: Vector2, from: Vector3) -> void:
	var rows := PlaceMarks.rows()
	if rows.is_empty():
		return
	var tint := MapWindow.own_marker_color()
	var taken: Array[Vector2] = []
	for row: Dictionary in rows:
		var world: Vector3 = row["world"]
		if world == Vector3.ZERO:
			continue
		var dist := from.distance_to(world)
		var placed := project(camera, world, box, MARGIN)
		# Two marked places on one spot (a shop and its ATM) sit side by side,
		# so both icons and distances read.
		var at: Vector2 = placed.get("point", Vector2.ZERO)
		for other: Vector2 in taken:
			if other.distance_to(at) < PLACE_GAP:
				at.x = other.x + PLACE_GAP
		taken.append(at)
		out.append({
			"point": at,
			"offscreen": bool(placed.get("offscreen", false)),
			"color": Color(tint, _alpha(dist)),
			"place": row["look"],
			"label": String(row["title"]),
			"bare": false,
			"meters": dist,
			"key": "place|%s" % row["key"],
		})


## Downed crewmates: a red cross badge over the body with the bleed-out ring
## draining, from anywhere on screen. While this player holds E on the body
## the ring turns green and fills with the revive.
func _collect_downed(out: Array[Dictionary], camera: Camera3D, box: Vector2, from: Vector3) -> void:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not player.is_downed():
			continue
		var world := player.downed_marker_point()
		var placed := project(camera, world, box, MARGIN)
		var revive := player.revive_hold_ratio()
		out.append({
			"point": placed.get("point", Vector2.ZERO),
			"offscreen": bool(placed.get("offscreen", false)),
			"color": REVIVE_GREEN if revive > 0.0 else DOWNED_RED,
			"downed": true,
			"ratio": revive if revive > 0.0 else player.downed_ratio(),
			"label": "%s  ·  %ds" % [player.display_name, ceili(player.downed_seconds_left())],
			"meters": from.distance_to(world),
		})


## Middle-mouse pings: the owner's name and distance under the triangle; off
## screen, a small triangle on the frame edge.
func _collect_pings(out: Array[Dictionary], camera: Camera3D, box: Vector2, from: Vector3) -> void:
	for node: Node in get_tree().get_nodes_in_group(PingMarker.GROUP):
		var ping := node as PingMarker
		if ping == null or ping.is_queued_for_deletion():
			continue
		var world := ping.label_point()
		var placed := project(camera, world, box, MARGIN)
		var color := ping.color
		color.a = ping.fade()
		out.append({
			"point": placed.get("point", Vector2.ZERO),
			"offscreen": bool(placed.get("offscreen", false)),
			"color": color,
			"ping": true,
			"label": ping.owner_name,
			"meters": from.distance_to(world),
		})


## Eye over a citizen or cop who has clocked a drawn gun. The ring is how
## close they are to reacting; it drains away once the gun is holstered.
func _collect_eye(out: Array[Dictionary], npc: Npc, ratio: float,
		camera: Camera3D, box: Vector2, from: Vector3) -> void:
	var world := PhysicsUtil.drawn_position(npc) + Vector3.UP * (LIFT + 0.6)
	var dist := from.distance_to(world)
	# A shopkeeper's eye on unpaid goods shows at any range, so whoever walked
	# off with them can see it filling.
	if dist > SUSPICION_RANGE_M and npc.shoplift_ratio() <= 0.01:
		return
	_eye_sound(npc)
	var placed := project(camera, world, box, MARGIN)
	var calm := EYE_LAW if npc.is_law() else EYE_CALM
	var color := calm.lerp(EYE_HOT, clampf(ratio, 0.0, 1.0))
	var beat := 0.5 + 0.5 * sin(_pulse * lerpf(3.0, 11.0, ratio))
	color.a = 0.86 + 0.14 * beat
	out.append({
		"point": placed.get("point", Vector2.ZERO),
		"offscreen": bool(placed.get("offscreen", false)),
		"color": color,
		"ratio": ratio,
		"eye": true,
		"meters": dist,
	})


## One sting per eye: it plays when [param npc]'s eye first shows and again
## only after it has gone away. Static so every marker layer shares it.
static func _eye_sound(npc: Npc) -> void:
	var id := npc.get_instance_id()
	var frame := Engine.get_process_frames()
	if int(_eyes_up.get(id, -100)) < frame - EYE_GONE_FRAMES:
		Sfx.play_ui(&"suspicion", -6.0)
	_eyes_up[id] = frame
	if _eyes_up.size() > 256:
		for key: Variant in _eyes_up.keys():
			if int(_eyes_up[key]) < frame - EYE_GONE_FRAMES:
				_eyes_up.erase(key)


func _draw() -> void:
	var font := UITheme.font_title()
	if font == null:
		font = ThemeDB.fallback_font
	for pin: Dictionary in _pins:
		var at: Vector2 = pin.get("point", Vector2.ZERO)
		var color: Color = pin.get("color", Color.WHITE)
		if bool(pin.get("eye", false)):
			_draw_eye(at, color)
			_draw_progress_ring(at, float(pin.get("ratio", 0.0)), color, EYE_RADIUS + 4.0)
			continue
		if bool(pin.get("downed", false)):
			_draw_downed(at, color)
			_draw_progress_ring(at, float(pin.get("ratio", 0.0)), color, DOWNED_RADIUS + 5.0)
			_draw_caption(font, at + Vector2(0.0, DOWNED_RADIUS + 10.0),
				"%s  ·  %s" % [pin.get("label", ""), _distance_text(float(pin.get("meters", 0.0)))], color)
			continue
		if bool(pin.get("ping", false)):
			var line := "%s  ·  %s" % [pin.get("label", ""), _distance_text(float(pin.get("meters", 0.0)))]
			if bool(pin.get("offscreen", false)):
				_draw_ping_glyph(at, color)
				_draw_caption(font, at + Vector2(0.0, 10.0), line, color)
			else:
				# The 3D triangle is right there; the name sits just above it.
				_draw_caption(font, at + Vector2(0.0, -20.0), line, color)
			continue
		var calling := bool(pin.get("call", false))
		if calling:
			_draw_call_bubble(at, color)
		elif pin.has("place"):
			CompassCatalog.paint_poi(self, pin["place"] as Dictionary, at, PLACE_R, color.a)
		elif bool(pin.get("outline", false)):
			MapWindow.paint_marker(self, at, WorldPrompt.DIAMOND_RADIUS + 1.0, color, color.a)
		else:
			_draw_marker(at, color)
		if pin.has("ratio"):
			_draw_progress_ring(at, float(pin.get("ratio", 0.0)), color, 16.0 if calling else -1.0)
		if _shows_distance(pin):
			_draw_caption(font, at + _distance_offset(pin),
				_distance_text(float(pin.get("meters", 0.0))), color)
		var fade := float(pin.get("caption_fade", 0.0))
		if fade <= 0.01:
			continue
		_draw_caption(font, at + Vector2(0.0, _caption_drop(pin)), Loc.text(String(pin.get("caption", ""))),
			Color(color, color.a * fade))


## Decides which objective pins get a caption this frame and eases each one
## in or out. A caption shows when its pin is on screen and close, or near
## the crosshair. Pins sharing a caption in one clump show it once (the one
## nearest the crosshair), and a caption that would overlap a better one is
## dropped. 911 callers always keep theirs.
func _place_captions(delta: float) -> void:
	var font := UITheme.font_title()
	if font == null:
		font = ThemeDB.fallback_font
	var center := get_viewport_rect().size * 0.5
	var wanted: Array[Dictionary] = []
	for pin: Dictionary in _pins:
		var calling := bool(pin.get("call", false))
		if not pin.has("key") and not calling:
			continue
		var text := _caption_text(pin)
		if text.is_empty():
			continue
		pin["caption"] = text
		var at: Vector2 = pin.get("point", Vector2.ZERO)
		var focus := at.distance_to(center)
		pin["focus"] = focus
		if calling or (not bool(pin.get("offscreen", false))
				and (float(pin.get("meters", 0.0)) <= CAPTION_NEAR_M or focus <= CAPTION_FOCUS_PX)):
			wanted.append(pin)
	wanted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ca := bool(a.get("call", false))
		if ca != bool(b.get("call", false)):
			return ca
		return float(a["focus"]) < float(b["focus"]))
	var placed: Array[Dictionary] = []
	var shown: Dictionary = {}
	for pin: Dictionary in wanted:
		var at: Vector2 = pin.get("point", Vector2.ZERO)
		var label := String(pin.get("label", ""))
		var sz := font.get_string_size(String(pin["caption"]), HORIZONTAL_ALIGNMENT_LEFT, -1, CAPTION_SIZE)
		var rect := Rect2(at + Vector2(-sz.x * 0.5, _caption_drop(pin)), sz).grow(3.0)
		var clash := false
		for other: Dictionary in placed:
			var twin := String(other["label"]) == label \
				and (other["at"] as Vector2).distance_to(at) <= CAPTION_CLUSTER_PX
			if twin or (other["rect"] as Rect2).intersects(rect):
				clash = true
				break
		if clash:
			continue
		placed.append({"label": label, "at": at, "rect": rect})
		shown[_caption_key(pin)] = true
	var step := delta / CAPTION_FADE
	var seen: Dictionary = {}
	for pin: Dictionary in _pins:
		if not pin.has("caption"):
			continue
		var key := _caption_key(pin)
		seen[key] = true
		var fade := move_toward(float(_caption_fade.get(key, 0.0)), 1.0 if shown.has(key) else 0.0, step)
		_caption_fade[key] = fade
		pin["caption_fade"] = fade
	for key: Variant in _caption_fade.keys():
		if not seen.has(key):
			_caption_fade.erase(key)


func _caption_key(pin: Dictionary) -> String:
	return String(pin.get("key", "call|%s" % pin.get("label", "")))


## The pin's name; its distance draws on its own line ([method _shows_distance]).
## A 911 caller keeps "CALLING 911  ·  12m" on one line. Bare pins have none.
func _caption_text(pin: Dictionary) -> String:
	if bool(pin.get("bare", false)):
		return ""
	var label := String(pin.get("label", "")).strip_edges()
	if bool(pin.get("call", false)):
		return "%s  ·  %s" % [label, _distance_text(float(pin.get("meters", 0.0)))]
	return label


## Objective pins (not bare ones, not 911 callers) always show their metres.
func _shows_distance(pin: Dictionary) -> bool:
	return pin.has("key") and not bool(pin.get("bare", false)) and not bool(pin.get("call", false))


## Where the distance line goes (its top centre, from the pin): under the
## diamond, clear of any progress ring. A pin parked on the frame edge keeps
## it on the inside, toward the middle of the screen, off the corner widgets.
func _distance_offset(pin: Dictionary) -> Vector2:
	var drop := PIN + 4.0 + (RING_GAP + RING_WIDTH if pin.has("ratio") else 0.0)
	var at: Vector2 = pin.get("point", Vector2.ZERO)
	var box := get_viewport_rect().size
	if bool(pin.get("offscreen", false)):
		var inward := (box * 0.5 - at).normalized()
		return inward * (PIN + 18.0) - Vector2(0.0, CAPTION_SIZE * 0.6)
	if at.y + drop + CAPTION_SIZE * 2.0 > box.y:
		return Vector2(0.0, -drop - CAPTION_SIZE - 2.0)
	return Vector2(0.0, drop)


## Name offset: under the distance line when the pin has one.
func _caption_drop(pin: Dictionary) -> float:
	var drop := PIN + 4.0 + (RING_GAP + RING_WIDTH if pin.has("ratio") else 0.0)
	if _shows_distance(pin):
		drop += CAPTION_SIZE + 3.0
	return drop


func _alpha(meters: float) -> float:
	if meters >= NEAR_FADE_M:
		return 1.0
	return lerpf(0.22, 1.0, clampf(meters / NEAR_FADE_M, 0.0, 1.0))


func _distance_text(meters: float) -> String:
	if meters >= 1000.0:
		return "%.1fkm" % (meters * 0.001)
	return "%dm" % int(round(meters))


## The prop marker's diamond: [constant WorldPrompt.DIAMOND_RADIUS] across
## with a black [constant WorldPrompt.DIAMOND_RIM] rim.
func _draw_marker(at: Vector2, color: Color) -> void:
	var r := WorldPrompt.DIAMOND_RADIUS
	var rim := WorldPrompt.DIAMOND_RIM
	draw_colored_polygon(PackedVector2Array([
		at + Vector2(0.0, -r - rim), at + Vector2(r + rim, 0.0),
		at + Vector2(0.0, r + rim), at + Vector2(-r - rim, 0.0),
	]), Color(WorldPrompt.BOX_COLOR, WorldPrompt.BOX_COLOR.a * color.a))
	draw_colored_polygon(PackedVector2Array([
		at + Vector2(0.0, -r), at + Vector2(r, 0.0), at + Vector2(0.0, r), at + Vector2(-r, 0.0),
	]), color)


func _draw_call_bubble(at: Vector2, color: Color) -> void:
	paint_call(self, at, color)


## Downed badge: a dark disc, a coloured disc and a white plus.
func _draw_downed(at: Vector2, color: Color) -> void:
	draw_circle(at, DOWNED_RADIUS + 1.8, Color(0.04, 0.02, 0.02, 0.9 * color.a))
	draw_circle(at, DOWNED_RADIUS, color)
	var ink := Color(1.0, 1.0, 1.0, color.a)
	var arm := DOWNED_RADIUS * 0.58
	var thick := DOWNED_RADIUS * 0.3
	draw_rect(Rect2(at - Vector2(arm, thick * 0.5), Vector2(arm * 2.0, thick)), ink)
	draw_rect(Rect2(at - Vector2(thick * 0.5, arm), Vector2(thick, arm * 2.0)), ink)


## Small upside-down triangle for a ping off the edge of the screen.
func _draw_ping_glyph(at: Vector2, color: Color) -> void:
	var r := 8.0
	var outline := PackedVector2Array([at + Vector2(-r - 1.6, -r * 0.7 - 1.4),
		at + Vector2(r + 1.6, -r * 0.7 - 1.4), at + Vector2(0.0, r + 1.8)])
	draw_colored_polygon(outline, Color(0.04, 0.04, 0.05, color.a))
	draw_colored_polygon(PackedVector2Array([at + Vector2(-r, -r * 0.7),
		at + Vector2(r, -r * 0.7), at + Vector2(0.0, r)]), color)


func _draw_eye(at: Vector2, color: Color) -> void:
	paint_eye(self, at, color)


## Red bubble with a white phone glyph. Used for citizens dialling 911 (and
## on the break-in tip card).
static func paint_call(canvas: CanvasItem, at: Vector2, color: Color) -> void:
	var radius := 12.0
	canvas.draw_circle(at, radius + 1.8, Color(0.05, 0.02, 0.02, color.a))
	canvas.draw_circle(at, radius, color)
	var ink := Color(0.98, 0.96, 0.94, color.a)
	var body := Rect2(at + Vector2(-3.1, -5.4), Vector2(6.2, 10.6))
	canvas.draw_rect(body, ink)
	canvas.draw_rect(Rect2(body.position + Vector2(0.9, 1.5), Vector2(4.4, 6.0)),
		Color(0.42, 0.07, 0.06, color.a))
	canvas.draw_circle(at + Vector2(0.0, 4.0), 0.7, ink)


## Charcoal disc with an almond eye and a dark pupil.
static func paint_eye(canvas: CanvasItem, at: Vector2, color: Color) -> void:
	var a := color.a
	canvas.draw_circle(at, EYE_RADIUS + 1.8, Color(0.03, 0.03, 0.04, 0.9 * a))
	canvas.draw_circle(at, EYE_RADIUS, Color(0.13, 0.13, 0.14, 0.94 * a))
	var half_w := 8.6
	var half_h := 5.0
	var lids := PackedVector2Array()
	var steps := 12
	for i in steps + 1:
		var t := float(i) / float(steps)
		lids.append(at + Vector2(lerpf(-half_w, half_w, t), -half_h * sin(PI * t)))
	for i in range(steps - 1, 0, -1):
		var t := float(i) / float(steps)
		lids.append(at + Vector2(lerpf(-half_w, half_w, t), half_h * sin(PI * t)))
	canvas.draw_colored_polygon(lids, color)
	canvas.draw_circle(at, 3.6, Color(0.07, 0.07, 0.08, a))
	canvas.draw_circle(at + Vector2(-1.2, -1.2), 1.1, Color(1.0, 1.0, 1.0, 0.85 * a))


## Ring around a pin filling clockwise from the top: 911 call progress.
func _draw_progress_ring(at: Vector2, ratio: float, color: Color, radius: float = -1.0) -> void:
	var r := radius if radius > 0.0 else PIN * 0.5 + RING_GAP
	var start := -PI * 0.5
	draw_arc(at, r, 0.0, TAU, 40, Color(0.04, 0.04, 0.05, color.a * 0.85), RING_WIDTH + 2.0, true)
	draw_arc(at, r, 0.0, TAU, 40, Color(color.r, color.g, color.b, color.a * 0.25), RING_WIDTH, true)
	var sweep := TAU * clampf(ratio, 0.0, 1.0)
	if sweep > 0.01:
		draw_arc(at, r, start, start + sweep, 40, color, RING_WIDTH, true)


func _draw_caption(font: Font, at: Vector2, text: String, color: Color) -> void:
	if text.is_empty() or font == null:
		return
	var fs := CAPTION_SIZE
	var sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pos := Vector2(at.x - sz.x * 0.5, at.y + sz.y)
	var ink := Color(color.r, color.g, color.b, color.a)
	var outline := Color(0.0, 0.0, 0.0, color.a)
	draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, outline)
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ink)


## Where a pin on [param node] sits. People: their chest. Doors: the middle of
## the shut panel ([code]doorway_point[/code]). Anything else: the middle of
## what it draws (its meshes, a shelf's stock block, a rack and its
## printers), so the diamond lands on the thing itself, never above it.
static func anchor_of(node: Node3D) -> Vector3:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return Vector3.ZERO
	if node is CharacterBody3D:
		return anchor_person(PhysicsUtil.drawn_position(node))
	if node.has_method(&"doorway_point"):
		return node.call(&"doorway_point") as Vector3
	var box := visual_box(node)
	if box.size != Vector3.ZERO:
		return box.get_center()
	return node.global_position


## Chest height over [param feet].
static func anchor_person(feet: Vector3) -> Vector3:
	return Vector3.ZERO if feet == Vector3.ZERO else feet + Vector3.UP * PERSON_LIFT


## Waist height over a bare floor spot (a socket with nothing on it).
static func anchor_spot(at: Vector3) -> Vector3:
	return Vector3.ZERO if at == Vector3.ZERO else at + Vector3.UP * SPOT_LIFT


## The door nearest [param at] within [param radius] (by doorway point), or null.
static func door_near(at: Vector3, tree: SceneTree, radius: float = 4.0) -> Node3D:
	if tree == null or at == Vector3.ZERO:
		return null
	var best: Node3D = null
	var best_d := radius
	for node: Node in tree.get_nodes_in_group(&"swing_door"):
		var door := node as Node3D
		if door == null or not door.has_method(&"doorway_point"):
			continue
		var d := (door.call(&"doorway_point") as Vector3).distance_to(at)
		if d <= best_d:
			best_d = d
			best = door
	return best


## World box of every visible mesh under [param node] (itself included),
## skipping scenery-sized ones. A sleeping shop hides its shelf stock, so when
## nothing shows the hidden meshes count. Empty when it has none.
static func visual_box(node: Node3D) -> AABB:
	var box := _mesh_box(node, true)
	return box if box.size != Vector3.ZERO else _mesh_box(node, false)


static func _mesh_box(node: Node3D, visible_only: bool) -> AABB:
	var box := AABB()
	var have := false
	var stack: Array[Node] = [node]
	while not stack.is_empty():
		var at: Node = stack.pop_back()
		var mesh := at as GeometryInstance3D
		if mesh != null and (mesh is MeshInstance3D or mesh is MultiMeshInstance3D) \
				and (mesh.is_visible_in_tree() or not visible_only):
			var local := _local_box(mesh)
			if local.size != Vector3.ZERO:
				var world := mesh.global_transform * local
				if world.size.length() <= ANCHOR_MAX_SPAN:
					box = world if not have else box.merge(world)
					have = true
		stack.append_array(at.get_children())
	return box if have else AABB()


## A mesh's own box. A multimesh's box is worked out from its instances (the
## server's copy is empty in headless runs and before the first draw).
static func _local_box(mesh: GeometryInstance3D) -> AABB:
	var multi := mesh as MultiMeshInstance3D
	if multi == null:
		return mesh.get_aabb()
	var mm := multi.multimesh
	if mm == null or mm.mesh == null:
		return AABB()
	var unit := mm.mesh.get_aabb()
	var shown := mm.instance_count if mm.visible_instance_count < 0 else mm.visible_instance_count
	var box := AABB()
	for i in mini(shown, 64):
		var one := mm.get_instance_transform(i) * unit
		box = one if i == 0 else box.merge(one)
	return box


## Project a world point into this HUD. Behind / off-frame points land on the
## rectangle edge so the pin stays readable from anywhere.
static func project(
		camera: Camera3D, world: Vector3, ui_size: Vector2, margin: float) -> Dictionary:
	var empty := {"point": ui_size * 0.5, "offscreen": true, "behind": true}
	if camera == null or not is_instance_valid(camera):
		return empty
	var source := camera.get_viewport()
	if source == null:
		return empty
	var view_size := source.get_visible_rect().size
	if view_size.x <= 0.0 or view_size.y <= 0.0 or ui_size.x <= 0.0 or ui_size.y <= 0.0:
		return empty
	var behind := camera.is_position_behind(world)
	if behind:
		return {
			"point": edge_point(_camera_dir(camera, world), ui_size, margin),
			"offscreen": true,
			"behind": true,
		}
	var raw := camera.unproject_position(world) * (ui_size / view_size)
	var clamped := clamp_to_frame(raw, ui_size, margin)
	var off := absf(raw.x - clamped.x) > 0.5 or absf(raw.y - clamped.y) > 0.5
	return {"point": clamped, "offscreen": off, "behind": false}


static func clamp_to_frame(point: Vector2, box: Vector2, margin: float) -> Vector2:
	var pad := Vector2(margin, margin)
	var lo := pad
	var hi := box - pad
	if hi.x < lo.x or hi.y < lo.y:
		return box * 0.5
	return point.clamp(lo, hi)


static func edge_point(dir: Vector2, box: Vector2, margin: float) -> Vector2:
	var heading := dir
	if heading.length_squared() < 0.0001:
		heading = Vector2(0.0, 1.0)
	heading = heading.normalized()
	var center := box * 0.5
	var half := box * 0.5 - Vector2(margin, margin)
	if half.x <= 0.0 or half.y <= 0.0:
		return center
	var sx := INF if absf(heading.x) < 0.0001 else half.x / absf(heading.x)
	var sy := INF if absf(heading.y) < 0.0001 else half.y / absf(heading.y)
	return center + heading * minf(sx, sy)


static func _camera_dir(camera: Camera3D, world: Vector3) -> Vector2:
	var local: Vector3 = camera.global_transform.affine_inverse() * world
	return screen_dir_from_local(local)


## Screen direction from the view center toward a point in camera space.
## +X is right, +Y is down. A marker behind you stays on that same side of
## the frame, and one straight behind sits on the bottom edge.
static func screen_dir_from_local(local: Vector3) -> Vector2:
	var dir := Vector2(local.x, -local.y)
	if dir.length_squared() < 0.0001:
		return Vector2(0.0, 1.0)
	return dir.normalized()
