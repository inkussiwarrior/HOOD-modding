class_name WallTint
extends RefCounted

## Wall paint for owned flats, buildings and garages (build mode PAINT).
##
## A paint job colours one room's walls: a layout room (one letter on one
## storey of a [BuildingInterior], [method BuildingInterior.paint_room_at])
## or a whole hand-built garage. The colour multiplies the wall texture's
## brightness ([constant SHADER], a lit next_pass on the building's own copy of
## each wall material), so the PSX texture detail and the lighting stay, a dark
## wallpaper takes a light coat, and the shared kit materials are never edited.
##
## State is household data: [member GameState.wall_tints], key
## "<property id>|<room>" -> [constant PALETTE] id, saved with the household and
## pushed to every peer with the rest of [GameState]. [RealEstate] calls
## [method apply_all] whenever it applies the owned properties; a building
## whose paint did not change is skipped ([constant SIG_META]).
##
## Requests: [method BuildController.request_paint] (client) ->
## [method BuildController.server_paint] (host checks [method target_at] and
## takes [constant PRICE] from the painter's cash).

const SHADER := preload("res://shaders/wall_tint.gdshader")
## Real-estate kinds whose walls take paint (shops and the crew HQ do not).
const KINDS: Array[StringName] = [&"flat", &"building", &"garage"]
## Room key of a hand-built garage: the whole hollow is one room.
const WHOLE := "all"
## Colour id that takes the paint off again (free).
const ORIGINAL := &"original"
## Cash per room and coat.
const PRICE := 25
## How far from the painter's body a wall may be (m).
const REACH := 8.0
## Hits steeper than this (|normal.y|) are floors or ceilings.
const WALL_NORMAL_Y := 0.35
## How far into the room a hit is moved to find its zone and room (m).
const INSET := 0.2
const MAX_BOXES := 48
const SIG_META := &"wall_tint_sig"
## Building meta: wall material -> its paint pass ([method coat_for]).
const MAT_META := &"wall_tint_coats_by_material"
## Mesh meta: surface -> its own material copy.
const COAT_META := &"wall_tint_copies"

## Paint chart: id, name, colour (multiplies the wall texture, so light shades).
const PALETTE: Array[Dictionary] = [
	{"id": &"cream", "name": "Cream", "color": Color(1.0, 0.93, 0.76)},
	{"id": &"mustard", "name": "Mustard", "color": Color(0.95, 0.8, 0.42)},
	{"id": &"terracotta", "name": "Terracotta", "color": Color(0.92, 0.6, 0.46)},
	{"id": &"rose", "name": "Rose", "color": Color(0.96, 0.72, 0.74)},
	{"id": &"lavender", "name": "Lavender", "color": Color(0.78, 0.72, 0.92)},
	{"id": &"sky", "name": "Sky", "color": Color(0.68, 0.81, 0.95)},
	{"id": &"denim", "name": "Denim", "color": Color(0.46, 0.56, 0.78)},
	{"id": &"teal", "name": "Teal", "color": Color(0.46, 0.72, 0.72)},
	{"id": &"mint", "name": "Mint", "color": Color(0.72, 0.9, 0.8)},
	{"id": &"sage", "name": "Sage", "color": Color(0.72, 0.8, 0.62)},
	{"id": &"olive", "name": "Olive", "color": Color(0.62, 0.65, 0.42)},
	{"id": &"slate", "name": "Slate", "color": Color(0.52, 0.55, 0.6)},
]

## Local only: the room under the crosshair while a colour is picked in build
## mode ([method set_preview]): {key, color}.
static var _preview: Dictionary = {}


static func row(id: StringName) -> Dictionary:
	for entry: Dictionary in PALETTE:
		if entry["id"] == id:
			return entry
	return {}


static func is_colour(id: StringName) -> bool:
	return id == ORIGINAL or not row(id).is_empty()


static func colour_of(id: StringName) -> Color:
	var entry := row(id)
	return entry["color"] if not entry.is_empty() else Color.WHITE


static func colour_name(id: StringName) -> String:
	if id == ORIGINAL:
		return "Original"
	return String(row(id).get("name", ""))


## A kit wall material ([InteriorKit.finish] copies keep the name).
static func is_wall_material(mat: Material) -> bool:
	return mat != null and mat.resource_name.begins_with("wall")


# --------------------------------------------------------------------------
# Where paint goes
# --------------------------------------------------------------------------

## The owned paint zone (a flat's, building's or garage's [ApartmentZone])
## holding [param point] that [param player] may build in, or null.
static func zone_at(point: Vector3, player: Node, tree: SceneTree) -> ApartmentZone:
	if tree == null:
		return null
	for node: Node in tree.get_nodes_in_group(ApartmentZone.GROUP):
		var zone := node as ApartmentZone
		if zone == null or zone.property_id == &"" or zone.business_id != &"":
			continue
		if not KINDS.has(RealEstate.kind_of(zone.property_id)):
			continue
		if zone.contains_point(point) and zone.allows_player(player):
			return zone
	return null


## The player may paint where they stand (build mode shows PAINT).
static func can_paint_here(player: Node3D) -> bool:
	if player == null or not player.is_inside_tree():
		return false
	return zone_at(player.global_position + Vector3.UP * 0.9, player, player.get_tree()) != null


## What a hit on [param collider] at [param point] / [param normal] would
## paint: {key, property, room, building} or {why} (a toast).
static func target_at(point: Vector3, normal: Vector3, collider: Object, player: Node,
		tree: SceneTree) -> Dictionary:
	if absf(normal.y) > WALL_NORMAL_Y:
		return {"why": "Walls only."}
	var flat := Vector3(normal.x, 0.0, normal.z).normalized()
	var inside := point + flat * INSET
	var zone := zone_at(inside, player, tree)
	if zone == null:
		return {"why": "Paint your own place."}
	var b := building_of(zone)
	if b == null or not b.is_shell_body(collider as Node):
		return {"why": "Walls only."}
	var room := WHOLE
	if RealEstate.kind_of(zone.property_id) != RealEstate.GARAGE:
		room = b.paint_room_at(b.to_local(inside))
		if room.is_empty():
			return {"why": "Walls only."}
	return {"key": "%s|%s" % [zone.property_id, room], "property": zone.property_id,
		"room": room, "building": b}


static func building_of(node: Node) -> BuildingInterior:
	var at := node
	while at != null and not (at is BuildingInterior):
		at = at.get_parent()
	return at as BuildingInterior


# --------------------------------------------------------------------------
# Drawing
# --------------------------------------------------------------------------

## Local: show [param color_id] on the room [param key] before it is bought
## ("" key: no preview). Cheap when nothing changed.
static func set_preview(key: String, color_id: StringName) -> void:
	var want := {} if key.is_empty() or color_id == &"" else {"key": key, "color": color_id}
	if want == _preview:
		return
	_preview = want
	apply_all()


static func preview_key() -> String:
	return String(_preview.get("key", ""))


## Applies [member GameState.wall_tints] (plus the local preview) to every
## owned flat, building and garage in the live world.
static func apply_all() -> void:
	if WorldRuntime.current == null or not WorldRuntime.current.is_inside_tree():
		return
	var per: Dictionary = {}   ## BuildingInterior -> {room: Color}
	var owner_of: Dictionary = {}   ## property id -> BuildingInterior
	for entry: Dictionary in RealEstate.listings():
		var id := StringName(entry.get("id", &""))
		if not KINDS.has(StringName(entry.get("kind", &""))):
			continue
		var b := RealEstate.property_building(id)
		if b == null:
			continue
		if not per.has(b):
			per[b] = {}
		if GameState.owns_property(id):
			owner_of[String(id)] = b
	var tints: Dictionary = GameState.wall_tints.duplicate()
	if not _preview.is_empty():
		tints[_preview["key"]] = _preview["color"]
	for key: Variant in tints:
		var parts := String(key).split("|")
		if parts.size() != 2 or not owner_of.has(parts[0]):
			continue
		var id := StringName(tints[key])
		if id == ORIGINAL or row(id).is_empty():
			continue
		(per[owner_of[parts[0]]] as Dictionary)[parts[1]] = colour_of(id)
	for b: BuildingInterior in per:
		apply_building(b, per[b])


## [param rooms]: room -> colour. Nothing happens while the building is still
## baking (it reapplies once furnished) or when its paint did not change.
static func apply_building(b: BuildingInterior, rooms: Dictionary) -> void:
	if not is_instance_valid(b) or not b.is_inside_tree():
		return
	if not b.is_furnished():
		if not b.furnished.is_connected(RealEstate.queue_apply):
			b.furnished.connect(RealEstate.queue_apply, CONNECT_ONE_SHOT)
		return
	var keys := rooms.keys()
	keys.sort()
	var sig := ""
	for key: Variant in keys:
		sig += "%s=%s;" % [key, (rooms[key] as Color).to_html(false)]
	if String(b.get_meta(SIG_META, "")) == sig:
		return
	b.set_meta(SIG_META, sig)
	var lo := PackedVector3Array()
	var hi := PackedVector3Array()
	var tint := PackedVector3Array()
	var shown := PackedColorArray()
	for key: Variant in keys:
		var colour: Color = rooms[key]
		var boxes: Array[AABB] = []
		if String(key) == WHOLE:
			boxes.append(AABB(b.interior_min, b.interior_max - b.interior_min).abs())
		else:
			boxes = b.paint_room_boxes(String(key))
		for box: AABB in boxes:
			if lo.size() >= MAX_BOXES:
				break
			lo.append(box.position)
			hi.append(box.end)
			var linear := colour.srgb_to_linear()
			tint.append(Vector3(linear.r, linear.g, linear.b))
			shown.append(colour)
	if lo.is_empty():
		for mi: MeshInstance3D in b.paint_meshes():
			_strip(mi)
		b.remove_meta(MAT_META)
		return
	var used := lo.size()
	lo.resize(MAX_BOXES)
	hi.resize(MAX_BOXES)
	tint.resize(MAX_BOXES)
	# One coat per wall material (it samples that material's texture).
	var coats: Dictionary = b.get_meta(MAT_META, {})
	for mi: MeshInstance3D in b.paint_meshes():
		_coat(mi, coats)
	for coat: ShaderMaterial in coats.values():
		coat.set_shader_parameter(&"box_count", used)
		coat.set_shader_parameter(&"box_lo", lo)
		coat.set_shader_parameter(&"box_hi", hi)
		coat.set_shader_parameter(&"box_tint", tint)
		coat.set_meta(&"shown", shown)
	b.set_meta(MAT_META, coats)


## Every wall surface of [param mi] draws its own copy of its material, with
## that material's coat (from [param coats], made when missing) as the next
## pass.
static func _coat(mi: MeshInstance3D, coats: Dictionary) -> void:
	if mi.mesh == null:
		return
	var copies: Dictionary = mi.get_meta(COAT_META, {})
	for s in mi.mesh.get_surface_count():
		var mat := mi.mesh.surface_get_material(s) as BaseMaterial3D
		if not is_wall_material(mat) or mat.uv1_triplanar:
			continue
		var coat := coats.get(mat) as ShaderMaterial
		if coat == null:
			coat = coat_for(mat)
			coats[mat] = coat
		var copy := copies.get(s) as Material
		if copy == null:
			copy = mat.duplicate() as Material
			copy.next_pass = coat
			copies[s] = copy
		mi.set_surface_override_material(s, copy)
	mi.set_meta(COAT_META, copies)


## A fresh paint pass for walls in [param mat] (its texture, colour and UVs).
static func coat_for(mat: BaseMaterial3D) -> ShaderMaterial:
	var coat := ShaderMaterial.new()
	coat.shader = SHADER
	if mat != null:
		coat.set_shader_parameter(&"albedo_tex", mat.albedo_texture)
		coat.set_shader_parameter(&"albedo_color", mat.albedo_color)
		coat.set_shader_parameter(&"uv1_scale", mat.uv1_scale)
		coat.set_shader_parameter(&"uv1_offset", mat.uv1_offset)
	return coat


static func _strip(mi: MeshInstance3D) -> void:
	if not mi.has_meta(COAT_META) or mi.mesh == null:
		return
	for s: Variant in (mi.get_meta(COAT_META) as Dictionary):
		if int(s) < mi.mesh.get_surface_count():
			mi.set_surface_override_material(int(s), null)
	mi.remove_meta(COAT_META)


## A box drawn in the paint pass, for the load's compile-ahead
## ([method BuildController.warm_ghost_looks]).
static func warm_instance() -> MeshInstance3D:
	var box := MeshInstance3D.new()
	box.name = "WallTintWarm"
	box.mesh = BoxMesh.new()
	box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var base := StandardMaterial3D.new()
	var coat := coat_for(base)
	var lo := PackedVector3Array()
	var hi := PackedVector3Array()
	var tint := PackedVector3Array()
	lo.resize(MAX_BOXES)
	hi.resize(MAX_BOXES)
	tint.resize(MAX_BOXES)
	lo[0] = -Vector3.ONE
	hi[0] = Vector3.ONE
	tint[0] = Vector3(0.5, 0.6, 0.4)
	coat.set_shader_parameter(&"box_count", 1)
	coat.set_shader_parameter(&"box_lo", lo)
	coat.set_shader_parameter(&"box_hi", hi)
	coat.set_shader_parameter(&"box_tint", tint)
	base.next_pass = coat
	box.material_override = base
	return box


## The paint colour [param b] draws at [param local] (its space) now (smoke /
## capture): the room whose box holds it, else white.
static func drawn_at(b: BuildingInterior, local: Vector3) -> Color:
	var coats: Dictionary = b.get_meta(MAT_META, {})
	if coats.is_empty():
		return Color.WHITE
	var coat := coats.values()[0] as ShaderMaterial
	var lo: PackedVector3Array = coat.get_shader_parameter(&"box_lo")
	var hi: PackedVector3Array = coat.get_shader_parameter(&"box_hi")
	var shown: PackedColorArray = coat.get_meta(&"shown", PackedColorArray())
	var n := int(coat.get_shader_parameter(&"box_count"))
	for i in mini(n, shown.size()):
		if local == local.clamp(lo[i], hi[i]):
			return shown[i]
	return Color.WHITE
