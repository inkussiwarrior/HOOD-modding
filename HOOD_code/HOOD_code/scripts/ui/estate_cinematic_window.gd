class_name EstateCinematicWindow
extends JuicyWindow

## REAL ESTATE PURCHASED: letterbox, a banner, and a camera that drifts a
## quarter turn round the front of the new property for a few seconds before
## handing the view back. Plays on every peer when the household buys a flat,
## a building or a shop.
##
## The shot ([method plan_shot]): the front, the side with the building's
## street door ([method door_front]; with no door, the side with the longest
## clear run, like `tools/estate_pictures.gd`), a [constant ARC_DEGREES] arc
## centred on it, close in, at a low height. Every point of the arc keeps a
## clear lens and a clear line to the property; a crowded corner pulls the
## camera in or narrows the arc ([constant ARC_FALLBACKS]).

const DURATION := 7.0
## A quarter turn, centred on the front.
const ARC_DEGREES := 90.0
## The arcs tried, widest first, when a neighbour crowds the ends.
const ARC_FALLBACKS: Array[float] = [ARC_DEGREES, 70.0, 50.0]
## Camera distance from the front face: this share of the footprint's longer
## side plus [constant STANDOFF_ADD], clamped.
const STANDOFF_SHARE := 0.45
const STANDOFF_ADD := 5.0
const STANDOFF_MIN := 7.0
const STANDOFF_MAX := 24.0
## The camera never comes closer to the face than this to find room.
const STANDOFF_FLOOR := 3.5
## Height above the look point: a share of the property's height plus a metre.
const RISE_SHARE := 0.35
const RISE_MIN := 3.0
const RISE_MAX := 11.0
## The lens keeps this much air round it (World layer).
const LENS_CLEARANCE := 0.8
## Points checked along the arc: at least this many, and one every
## [constant ARC_STEP] metres of it, so half the lens clearance holds between
## them too.
const ARC_SAMPLES := 13
const ARC_STEP := 0.75
## Pull-in per try when the arc is not clear.
const RADIUS_STEP := 1.5
## The line to the property may stop this far outside its box (facades stand
## a little proud of the interior hollow).
const FACADE_SLACK := 2.5
## ...and no higher than this over the property's top (a roof, its parapet).
const ROOF_SLACK := 1.0
## Props whose collider lies this close to the lens are checked for a mesh
## round it (tree crowns); only meshes at most [constant CROWN_MAX] across.
const CROWN_REACH := 3.5
const CROWN_MAX := 10.0
## The last height tried per face, over the look point: eye level, under a
## gas station canopy or an awning.
const RISE_LOW := 1.2
const WORLD_MASK := 1
const GOLD := Color(1.0, 0.82, 0.32)
const CARD_WIDTH := 640.0
## Card top, as a share of the screen height.
const CARD_HEIGHT := 0.3
## The camera looks at the ground floor: this share of the property's height
## up from its base (the middle of the bottom third), at least
## [constant LOOK_MIN] and at most [constant LOOK_MAX] metres up.
const LOOK_SHARE := 1.0 / 6.0
const LOOK_MIN := 1.5
const LOOK_MAX := 4.0

var _camera: Camera3D
## The planned shot ([method plan_shot]).
var _shot: Dictionary = {}
## Where the camera looks: the property's entrance level.
var _look := Vector3.ZERO
var _t := 0.0
## The same unfolding card as OBJECTIVE COMPLETE, bigger and gold, centred a
## little above the middle.
var _card: HudPopup
var _pop_dummy: Control
var _bars: Array[ColorRect] = []
var _banner: Control
var _hud_was_visible := true


func _on_ready_configured() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	RealEstate.purchased.connect(_on_property_bought)
	Turf.business_bought.connect(_on_business_bought)
	set_process(false)


func _build() -> void:
	for top: bool in [true, false]:
		var bar := ColorRect.new()
		bar.color = Color.BLACK
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.anchor_right = 1.0
		bar.anchor_top = 0.0 if top else 1.0
		bar.anchor_bottom = 0.0 if top else 1.0
		bar.offset_top = 0.0 if top else -84.0
		bar.offset_bottom = 84.0 if top else 0.0
		add_child(bar)
		_bars.append(bar)
	_banner = _panel
	_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_card = HudPopup.new()
	_card.width = CARD_WIDTH
	_card.title_size = 34
	_card.kicker_size = 18
	_panel.add_child(_card)
	_card.anchor_left = 0.5
	_card.anchor_right = 0.5
	_card.anchor_top = CARD_HEIGHT
	_card.anchor_bottom = CARD_HEIGHT
	_card.offset_left = -CARD_WIDTH * 0.5
	_card.offset_right = CARD_WIDTH * 0.5
	_card.offset_top = 0.0
	_card.offset_bottom = 0.0
	var skip := InputHints.key_line("[ESC] Skip", UITheme.FONT_SM, UITheme.TEXT_MUTED)
	skip.alignment = FlowContainer.ALIGNMENT_CENTER
	skip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	skip.anchor_left = 0.0
	skip.anchor_right = 1.0
	skip.anchor_top = 1.0
	skip.anchor_bottom = 1.0
	skip.offset_top = -56.0
	skip.offset_bottom = -30.0
	# Over the bottom letterbox bar.
	add_child(skip)
	# The window pop would squash the whole layer; the card animates itself.
	_pop_dummy = Control.new()
	_pop_dummy.visible = false
	add_child(_pop_dummy)


func _on_property_bought(id: StringName) -> void:
	var row := HeistCatalog.property(id)
	var box := RealEstate.property_bounds(id)
	var at := RealEstate.property_center(id)
	if box.size == Vector3.ZERO and at == Vector3.ZERO:
		return
	if box.size == Vector3.ZERO:
		box = AABB(at - Vector3(6, 0, 6), Vector3(12, 10, 12))
	var what := {&"building": "Whole building", &"garage": "Garage"}.get(StringName(row.get("kind", &"")), "Apartment") as String
	play("REAL ESTATE PURCHASED", String(row.get("name", "Property")),
		"%s  ·  %s  ·  %s" % [what, GameState.format_money(int(row.get("price", 0))),
			_district_line(box.get_center())], box, door_front(RealEstate.property_building(id)))


func _on_business_bought(id: StringName) -> void:
	var at := Turf.shop_position(id)
	if at == Vector3.ZERO:
		return
	var row := TurfCatalog.business(id)
	play("BUSINESS PURCHASED", String(row.get("name", "Business")),
		"%s  ·  %s / hour  ·  %s" % [GameState.format_money(int(row.get("price", 0))),
			GameState.format_money(int(Turf.shop_rate(id))), _district_line(at)],
		business_bounds(at), door_front(business_building(at)))


## The shop building round [param at] (its shopkeeper), else a 14 m box.
static func business_bounds(at: Vector3) -> AABB:
	var b := business_building(at)
	if b != null:
		return b.global_transform * AABB(b.interior_min, b.interior_max - b.interior_min)
	return AABB(at - Vector3(7, 0, 7), Vector3(14, 9, 14))


## The [BuildingInterior] whose hollow holds [param at] (a shopkeeper), or null.
static func business_building(at: Vector3) -> BuildingInterior:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	for node: Node in tree.get_nodes_in_group(BuildingInterior.GROUP):
		var b := node as BuildingInterior
		if b == null or not b.is_inside_tree():
			continue
		var box := b.global_transform * AABB(b.interior_min, b.interior_max - b.interior_min)
		var near := box.grow(0.6)
		if at.x >= near.position.x and at.x <= near.end.x and at.z >= near.position.z \
				and at.z <= near.end.z and at.y >= near.position.y - 1.0 and at.y <= near.end.y:
			return b
	return null


## World direction out of [param b]'s front, flat; ZERO when it has none. The
## purchase shot centres its arc on it ([method plan_shot]). A storefront or
## entrance piece by an outer wall wins ([method storefront_side]): a hand-built
## shop's first swing door can be its staff door out the back (Save-Rite's).
## Otherwise the ground-floor street door
## ([method BuildingInterior.street_door_frame]).
static func door_front(b: BuildingInterior) -> Vector3:
	if b == null or not b.is_inside_tree():
		return Vector3.ZERO
	var out := storefront_side(b)
	if out == Vector3.ZERO:
		var frame := b.street_door_frame()
		if frame.is_empty():
			return Vector3.ZERO
		out = (frame["xf"] as Transform3D).basis.z
	out = b.global_basis * out
	out.y = 0.0
	return out.normalized() if out.length() > 0.01 else Vector3.ZERO


## [param b]'s side wall (local unit axis) that holds a storefront or entrance
## piece ([constant BuildingInterior.STREET_FRONT_PATTERN]: Storefront,
## EntranceArch, EntranceSpot, FrontDoor, Doorway) within
## [constant BuildingInterior.STREET_DOOR_SLACK] of it; ZERO when none does.
static func storefront_side(b: BuildingInterior) -> Vector3:
	var front := RegEx.create_from_string(BuildingInterior.STREET_FRONT_PATTERN)
	var lo := b.interior_min
	var hi := b.interior_max
	for node: Node in b.find_children("*", "Node3D", true, false):
		if not front.search(String(node.name)) or String(b.get_path_to(node)).begins_with("Generated"):
			continue
		# The middle of its parts (a storefront is a group at the origin).
		var sum := Vector3.ZERO
		var n := 0
		for child: Node in node.get_children():
			if child is Node3D:
				sum += b.to_local((child as Node3D).global_position)
				n += 1
		var at := sum / n if n > 0 else b.to_local((node as Node3D).global_position)
		var best := INF
		var out := Vector3.ZERO
		for dir: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
			var gap := absf(maxf(lo.dot(dir), hi.dot(dir)) - at.dot(dir))
			if gap < best:
				best = gap
				out = dir
		if best <= BuildingInterior.STREET_DOOR_SLACK:
			return out
	return Vector3.ZERO


func _district_line(at: Vector3) -> String:
	var district := TurfCatalog.district_at(at)
	if district.is_empty():
		return "Kastel ground"
	return "%s  %d%% Kastel" % [district["name"], roundi(Turf.share(StringName(district["id"])) * 100.0)]


## [param door]: the way out through the street door ([method door_front]);
## the arc is centred on it when it has room, else on the most open face.
func play(kicker: String, title: String, sub: String, bounds: AABB, door: Vector3 = Vector3.ZERO) -> void:
	if WorldRuntime.current == null:
		return
	_shot = plan_shot(bounds, WorldRuntime.current.get_world_3d().direct_space_state, door)
	_look = _shot["look"]
	_t = 0.0
	if not is_open:
		UIManager.open(window_id)
	Sfx.play_ui(&"real_estate_bought", -4.0)
	_card.play({"title": kicker, "body": title, "sub": sub, "tone": GOLD,
		"hold": DURATION - 1.6})


func _on_before_open() -> void:
	if _camera == null or not is_instance_valid(_camera):
		_camera = Camera3D.new()
		_camera.name = "EstateCinematicCamera"
		_camera.fov = 58.0
		_camera.far = 900.0
		_camera.cull_mask = BuildingInterior.without_fp(_camera.cull_mask)
	if _camera.get_parent() == null:
		WorldRuntime.current.local_fx.add_child(_camera)
	_place_camera(0.0)
	_camera.make_current()
	var hud := UIManager.hud_node()
	_hud_was_visible = hud == null or hud.visible
	if hud != null:
		hud.visible = false
	set_process(true)


func _on_before_close() -> void:
	set_process(false)
	var hud := UIManager.hud_node()
	if hud != null:
		hud.visible = _hud_was_visible
	if _camera != null and is_instance_valid(_camera):
		_camera.clear_current(false)
		_camera.queue_free()
	_camera = null
	var player := UIManager.local_player as Player
	if player != null and player.camera != null:
		player.camera.make_current()


func _process(delta: float) -> void:
	_t += delta
	_place_camera(clampf(_t / DURATION, 0.0, 1.0))
	if _t >= DURATION:
		close()


func _place_camera(k: float) -> void:
	if _camera == null or not _camera.is_inside_tree() or _shot.is_empty():
		return
	# Sine ease: a slow drift that starts and settles gently.
	_camera.global_position = shot_point(_shot, 0.5 - 0.5 * cos(PI * k))
	_camera.look_at(_look, Vector3.UP)


## Camera position at [param k] (0..1 along the arc) of a [method plan_shot].
static func shot_point(shot: Dictionary, k: float) -> Vector3:
	var arc := deg_to_rad(float(shot["arc"]))
	var yaw := float(shot["yaw"]) - arc * 0.5 + arc * k
	var r := float(shot["radius"])
	var at := shot["center"] as Vector3
	return Vector3(at.x + sin(yaw) * r, float(shot["y"]), at.z + cos(yaw) * r)


## The look point for [param bounds]: centred over the footprint, at the
## ground floor (the arc's height and radius do not depend on it).
static func look_target(bounds: AABB) -> Vector3:
	var at := bounds.get_center()
	at.y = bounds.position.y + clampf(bounds.size.y * LOOK_SHARE, LOOK_MIN, LOOK_MAX)
	return at


## The faces of [param bounds], most open ground (the street) first, as unit
## axes: rays out from each face at head height, the longest clear run wins
## (the same test as `tools/estate_pictures.gd` `_open_front`).
static func open_fronts(bounds: AABB, space: PhysicsDirectSpaceState3D) -> Array[Vector3]:
	var runs: Array[Array] = []
	var center := bounds.get_center()
	for dir: Vector3 in [Vector3.BACK, Vector3.FORWARD, Vector3.RIGHT, Vector3.LEFT]:
		var half := absf(bounds.size.dot(dir)) * 0.5
		var side := Vector3.UP.cross(dir)
		var run := 0.0
		for slide: float in [-0.3, 0.0, 0.3]:
			var across := side * absf(bounds.size.dot(side)) * slide
			var from := Vector3(center.x, bounds.position.y + 2.0, center.z) + dir * (half + 1.5) + across
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + dir * 40.0, WORLD_MASK))
			run += 40.0 if hit.is_empty() else from.distance_to(hit["position"] as Vector3)
		runs.append([run, dir])
	runs.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	var out: Array[Vector3] = []
	for row: Array in runs:
		out.append(row[1] as Vector3)
	return out


## The purchase shot for [param bounds]: {center, look, yaw (the arc's
## middle), arc (degrees), radius, y, front, wanted (the radius it aimed for),
## seen (every point sees the property)}. The camera keeps one radius and
## height, so the move is a pure slow arc. [param door] (the way out through
## the street door, [method door_front]) is the front when given: its face
## gets both seeing passes before any other face. Otherwise the street face is
## the most open one ([method open_fronts]), then the next. Per face: the
## planned height, a little higher, then eye level ([constant RISE_LOW]), the
## widest arc first, the radius from
## [code]wanted[/code] in. The first pass wants every point of the arc to see
## the property within three quarters of the radius, the next any radius, the
## last only a clear lens.
## Geometry and physics queries only, so smoke checks every listing.
static func plan_shot(bounds: AABB, space: PhysicsDirectSpaceState3D,
		door: Vector3 = Vector3.ZERO) -> Dictionary:
	var look := look_target(bounds)
	var center := bounds.get_center()
	center.y = look.y
	var span := maxf(bounds.size.x, bounds.size.z)
	var standoff := clampf(span * STANDOFF_SHARE + STANDOFF_ADD, STANDOFF_MIN, STANDOFF_MAX)
	var base_y := look.y + clampf(bounds.size.y * RISE_SHARE + 1.0, RISE_MIN, RISE_MAX)
	var room := bounds.grow(FACADE_SLACK)
	door.y = 0.0
	var has_door := door.length() > 0.01
	var fronts: Array[Vector3] = []
	if has_door:
		door = door.normalized()
		fronts.append(door)
	for open: Vector3 in open_fronts(bounds, space):
		# The open face the door is in gives way to the door's own direction.
		if fronts.size() < 2 and not (has_door and open.dot(door) > 0.7):
			fronts.append(open)
	# [pass, face]: the door's face through both seeing passes first.
	var tries: Array = []
	if has_door:
		tries.append([0, door])
		tries.append([1, door])
	for pass_i in 3:
		for front: Vector3 in fronts:
			if not (has_door and front == door and pass_i < 2):
				tries.append([pass_i, front])
	for attempt: Array in tries:
		var pass_i := int(attempt[0])
		var front: Vector3 = attempt[1]
		var need_view := pass_i < 2
		var depth := face_depth(bounds, front)
		# 45 degrees off the front the lens still stands in front of the face.
		var wanted := maxf(depth + standoff, (depth + STANDOFF_FLOOR) * 1.42)
		var inner := wanted * 0.75 if pass_i == 0 else depth + STANDOFF_FLOOR
		var yaw := atan2(front.x, front.z)
		for y: float in [base_y, base_y + 2.5, look.y + RISE_LOW]:
			for arc_deg: float in ARC_FALLBACKS:
				var r := wanted
				while r >= inner - 0.01:
					var shot := {
						"center": center, "look": look, "yaw": yaw, "arc": arc_deg, "radius": r,
						"y": y, "front": front, "wanted": wanted, "seen": need_view,
					}
					if arc_clear(shot, room, space, need_view):
						return shot
					r -= RADIUS_STEP
	# Nothing clear: the street face, the narrowest arc, from where it wanted.
	var front0: Vector3 = fronts[0] if not fronts.is_empty() else Vector3.BACK
	var depth0 := face_depth(bounds, front0)
	var wanted0 := maxf(depth0 + standoff, (depth0 + STANDOFF_FLOOR) * 1.42)
	return {
		"center": center, "look": look, "yaw": atan2(front0.x, front0.z),
		"arc": ARC_FALLBACKS[ARC_FALLBACKS.size() - 1], "radius": wanted0, "y": base_y,
		"front": front0, "wanted": wanted0, "seen": false,
	}


## Half the depth of [param bounds] seen along [param front] (any flat direction).
static func face_depth(bounds: AABB, front: Vector3) -> float:
	return (absf(bounds.size.x * front.x) + absf(bounds.size.z * front.z)) * 0.5


## Every point of [param shot]'s arc, about a metre apart, has a clear lens
## (and with [param need_view] sees the property).
static func arc_clear(shot: Dictionary, room: AABB, space: PhysicsDirectSpaceState3D,
		need_view: bool = true) -> bool:
	var length := deg_to_rad(float(shot["arc"])) * float(shot["radius"])
	var steps := maxi(ARC_SAMPLES - 1, ceili(length / ARC_STEP))
	for i in steps + 1:
		if not lens_clear_at(shot_point(shot, float(i) / float(steps)), shot["look"], room, space, need_view):
			return false
	return true


## A lens at [param at] stands outside every building hollow and tree crown
## ([constant CROWN_REACH]), has
## [param clearance] metres of air round it and, with [param need_view], sees
## the property: the first World hit on the way to [param look] is inside
## [param room] and no more than [constant ROOF_SLACK] over its top (a gas
## station's canopy roof is not the shop).
static func lens_clear_at(at: Vector3, look: Vector3, room: AABB,
		space: PhysicsDirectSpaceState3D, need_view: bool = true,
		clearance: float = LENS_CLEARANCE) -> bool:
	# A room's walls can leave the lens clear while a window lets the line out
	# (Tenements Pizza was shot from a walk-up's stairwell).
	if BuildingInterior.around(at, Engine.get_main_loop() as SceneTree) != null:
		return false
	var probe := PhysicsShapeQueryParameters3D.new()
	var ball := SphereShape3D.new()
	ball.radius = clearance
	probe.shape = ball
	probe.collision_mask = WORLD_MASK
	probe.transform = Transform3D(Basis.IDENTITY, at)
	if not space.intersect_shape(probe, 1).is_empty():
		return false
	# A prop's mesh can reach well past its collider (a street tree's crown
	# round its trunk): the lens stays out of nearby small props' mesh boxes.
	ball.radius = CROWN_REACH
	for hit: Dictionary in space.intersect_shape(probe, 12):
		var body := hit.get("collider") as Node
		if body == null:
			continue
		for child: Node in body.get_children():
			var mesh := child as MeshInstance3D
			if mesh == null or mesh.mesh == null:
				continue
			var box := mesh.global_transform * mesh.mesh.get_aabb()
			if box.get_longest_axis_size() <= CROWN_MAX and box.has_point(at):
				return false
	if not need_view:
		return true
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(at, look, WORLD_MASK))
	if hit.is_empty():
		return true
	var end := hit["position"] as Vector3
	return room.has_point(end) and end.y <= room.end.y - FACADE_SLACK + ROOF_SLACK


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed and _t > 0.6:
		close()
		accept_event()


func _pop_target() -> Control:
	return _pop_dummy if _pop_dummy != null else _panel
