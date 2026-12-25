@tool
class_name MoneyStack
extends StaticBody3D

## Heist reward block. Sits under a [HeistSite]'s `Loot` node. Holding E for
## [constant PACK_SECONDS] packs it into a `money_bag` pickup worth whatever
## [Heists] rolled for this stack. The value shows in the prompt ("$1600").
##
## Purely a view: visibility, value and whether it can be packed all come from
## [method Heists.stack_state]. Duplicate freely and move by hand.

const PACK_SECONDS := 3.0
const BILL_GREEN := Color(0.24, 0.5, 0.28)
const BILL_DARK := Color(0.16, 0.36, 0.2)
const BAND := Color(0.86, 0.8, 0.52)
## [method bag_rest_pose]: rings tried round the stack (radius m, spots), the
## stack's own spot first.
const BAG_RINGS: Array[Vector2] = [Vector2(0.0, 1), Vector2(0.3, 8), Vector2(0.55, 12)]
## Second pass, onto the floor below a full table or counter.
const BAG_FLOOR_RINGS: Array[Vector2] = [Vector2(0.7, 12), Vector2(1.0, 16), Vector2(1.3, 16)]
## How far below the stack that floor may be (m).
const BAG_FLOOR_DROP := 1.6
## What a set-down bag must not overlap: World, players (the packer may
## stand on the table: a bag spawned in a capsule is flung off), NPCs,
## PlacedProp, Storage (and other money bags, [method _holds_money_bag]).
const BAG_BLOCK_MASK := 1 | 2 | 4 | 16 | 512
## Gap under a set-down bag (m).
const BAG_CLEARANCE := 0.02
## A spot's surface may sit this far off the stack's (m): the same table.
const BAG_SURFACE_SLACK := 0.08
## Points this share of the bag's length either side of its middle must
## rest on that surface too.
const BAG_SUPPORT := 0.3

## Bundles per row / rows. Cosmetic only — the value comes from the catalog roll.
@export_range(1, 4, 1) var columns: int = 2
@export_range(1, 4, 1) var rows: int = 2
@export_range(1, 5, 1) var layers: int = 3

var _interact: Interactable
var _visual: Node3D
## See [method _shared_materials].
static var _materials: Array[StandardMaterial3D] = []
var _shape: CollisionShape3D
var _ring: MeshInstance3D
var _ring_mesh: ImmediateMesh


func _ready() -> void:
	_build_visual()
	_build_shape()
	if Engine.is_editor_hint():
		return
	add_to_group(&"money_stack")
	collision_layer = 16
	collision_mask = 0
	_build_interact()
	if Heists != null and not Heists.heists_changed.is_connected(_refresh):
		Heists.heists_changed.connect(_refresh)
	_refresh.call_deferred()


func site() -> HeistSite:
	var node: Node = get_parent()
	while node != null:
		if node is HeistSite:
			return node as HeistSite
		node = node.get_parent()
	return null


## The site this stack belongs to: the [HeistSite] above it, or for one
## placed outside a site's Loot, the site it stands in.
func site_id() -> StringName:
	var host := site()
	if host != null:
		return host.site_id
	return HeistSite.site_of(self) if is_inside_tree() else &""


func stack_value() -> int:
	return int(_state().get("value", 0))


func _state() -> Dictionary:
	if Heists == null:
		return {"visible": true, "value": 0, "packable": false}
	return Heists.stack_state(site_id(), name)


## Show / hide from [method Heists.stack_state] now: a packed stack's box is
## gone before its money bag is set down on the same spot.
func refresh() -> void:
	_refresh()


## Server: where this stack's money bag [param bag] (a 1.13 m duffel, far
## bigger than the stack) is set down: on the surface the stack lay on, at
## the stack or the nearest spot round it ([constant BAG_RINGS]) where the
## bag's box is clear of walls, furniture and other loot and the surface
## holds most of its length, turned square to the stack either way. When the
## stack's table or shelf has no such room, the nearest clear spot on the
## floor below it ([constant BAG_FLOOR_RINGS]). Every spot is in plain line
## from the stack (not through a wall or glass). Else the stack's own spot.
func bag_rest_pose(bag: ItemPickup) -> Transform3D:
	var base := global_position
	var yaw := global_rotation.y
	var lift := bag.drop_extent_y() + BAG_CLEARANCE
	var fallback := Transform3D(Basis(Vector3.UP, yaw), base + Vector3.UP * lift)
	if not is_inside_tree():
		return fallback
	var space := get_world_3d().direct_space_state
	var full := bag.full_box()
	var exclude: Array[RID] = [get_rid(), bag.get_rid()]
	var query := PhysicsShapeQueryParameters3D.new()
	var shape := BoxShape3D.new()
	shape.size = full.size - Vector3.ONE * 0.02
	query.shape = shape
	query.collision_mask = BAG_BLOCK_MASK
	query.exclude = exclude
	for pass_ in 2:
		var rings := BAG_RINGS if pass_ == 0 else BAG_FLOOR_RINGS
		var drop := 0.4 if pass_ == 0 else BAG_FLOOR_DROP
		for ring: Vector2 in rings:
			var steps := 1 if ring.x <= 0.0 else int(ring.y)
			for i in steps:
				var ang := TAU * float(i) / float(steps)
				var spot := base + Vector3(cos(ang), 0.0, sin(ang)) * ring.x
				# Reached from the stack's side: never through a wall, a teller's
				# glass or a shelf back.
				if ring.x > 0.0:
					var sight := PhysicsRayQueryParameters3D.create(base + Vector3.UP * 0.15,
						spot + Vector3.UP * 0.15, 1 | 16)
					sight.exclude = exclude
					if not space.intersect_ray(sight).is_empty():
						continue
				var floor_y := _surface_at(space, spot, exclude, drop)
				if not is_finite(floor_y) or floor_y > base.y + BAG_SURFACE_SLACK 						or (pass_ == 0 and floor_y < base.y - BAG_SURFACE_SLACK):
					continue
				var on := Vector3(spot.x, floor_y, spot.z)
				for turn: float in [0.0, PI * 0.5]:
					var basis := Basis(Vector3.UP, yaw + turn)
					var pose := Transform3D(basis, on + Vector3.UP * lift)
					query.transform = pose
					query.collision_mask = BAG_BLOCK_MASK
					if not space.intersect_shape(query, 1).is_empty():
						continue
					query.collision_mask = ItemPickup.BODY_LAYER
					if _holds_money_bag(space.intersect_shape(query, 8)):
						continue
					# Most of its length on the same surface, so it cannot tip off.
					var reach := basis.x * full.size.x * BAG_SUPPORT
					if absf(_surface_at(space, on + reach, exclude) - floor_y) > 0.05 							or absf(_surface_at(space, on - reach, exclude) - floor_y) > 0.05:
						continue
					return pose
	return fallback


## A loose-item query's hits hold a money bag (another stack's, packed a
## moment ago); other loose clutter just gets pushed.
static func _holds_money_bag(hits: Array[Dictionary]) -> bool:
	for hit: Dictionary in hits:
		var pickup := hit.get("collider") as ItemPickup
		if pickup != null and pickup.is_money_bag():
			return true
	return false


## Height of the first surface under [param at] (World / PlacedProp), from
## 0.3 m above it to [param drop] below, or INF.
static func _surface_at(space: PhysicsDirectSpaceState3D, at: Vector3, exclude: Array[RID], drop: float = 0.4) -> float:
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.3, at + Vector3.DOWN * drop, 1 | 16)
	q.exclude = exclude
	var hit := space.intersect_ray(q)
	return INF if hit.is_empty() else (hit["position"] as Vector3).y


func _refresh() -> void:
	var state := _state()
	var show := bool(state.get("visible", true))
	if _visual != null:
		_visual.visible = show
	if _shape != null:
		_shape.disabled = not show
	if _interact != null:
		_interact.enabled = show
		_interact.collision_layer = 8 if show else 0
		_interact.refresh_visuals()


func _prompt(_player: Node) -> String:
	var state := _state()
	if not bool(state.get("packable", false)):
		return "Plan this heist at the HQ computer"
	return "Hold to package  %s" % GameState.format_money(int(state.get("value", 0)))


func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null or Heists == null:
		return
	Heists.server_pack_stack(site_id(), name, p, self)


func _build_interact() -> void:
	_interact = get_node_or_null(^"Interactable") as Interactable
	if _interact == null:
		_interact = Interactable.new()
		_interact.name = "Interactable"
		add_child(_interact)
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = _footprint() + Vector3(0.3, 0.3, 0.3)
		col.shape = box
		col.position = Vector3.UP * (_footprint().y * 0.5)
		_interact.add_child(col)
	_interact.display_name = "Money"
	_interact.verb = "Package"
	_interact.hold_time = PACK_SECONDS
	_interact.max_distance = 2.6
	_interact.sound_on_interact = &"money"
	_interact.punch_on_interact = false
	_interact.visual_root_path = ^"../Visual"
	_interact.prompt_provider = _prompt
	_interact.info_provider = func(_p: Node) -> bool: return not bool(_state().get("packable", false))
	_interact.refresh_visuals()
	if not _interact.interacted.is_connected(_on_interacted):
		_interact.interacted.connect(_on_interacted)
	if not _interact.hold_ratio_changed.is_connected(_on_hold_ratio):
		_interact.hold_ratio_changed.connect(_on_hold_ratio)
	_build_ring()


func _on_hold_ratio(ratio: float) -> void:
	_draw_ring(ratio)


func _build_ring() -> void:
	if _ring != null:
		return
	_ring = MeshInstance3D.new()
	_ring.name = "HoldRing"
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring.position = Vector3.UP * (_footprint().y + 0.18)
	_ring_mesh = ImmediateMesh.new()
	_ring.mesh = _ring_mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color.WHITE
	_ring.material_override = mat
	add_child(_ring)
	_draw_ring(0.0)


func _draw_ring(ratio: float) -> void:
	if _ring_mesh == null or _ring == null:
		return
	_ring.visible = ratio > 0.01
	_ring_mesh.clear_surfaces()
	if ratio <= 0.01:
		return
	const SEGS := 36
	const OUTER := 0.28
	const INNER := 0.18
	var track := Color(0.04, 0.06, 0.05, 0.72)
	var fill := Color(0.96, 0.72, 0.22, 0.95)
	_ring_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in SEGS + 1:
		var t := TAU * float(i) / float(SEGS)
		var dir := Vector3(cos(t), 0.0, sin(t))
		_ring_mesh.surface_set_color(track)
		_ring_mesh.surface_add_vertex(dir * OUTER)
		_ring_mesh.surface_add_vertex(dir * INNER)
	_ring_mesh.surface_end()
	var filled := clampi(int(round(float(SEGS) * clampf(ratio, 0.0, 1.0))), 1, SEGS)
	_ring_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in filled + 1:
		var t := -PI * 0.5 + TAU * float(i) / float(SEGS)
		var dir := Vector3(cos(t), 0.02, sin(t))
		_ring_mesh.surface_set_color(fill)
		_ring_mesh.surface_add_vertex(dir * OUTER)
		_ring_mesh.surface_add_vertex(dir * INNER)
	_ring_mesh.surface_end()


func _footprint() -> Vector3:
	return Vector3(0.17 * columns + 0.02, 0.07 * layers, 0.34 * rows * 0.5 + 0.02)


func _build_shape() -> void:
	_shape = get_node_or_null(^"Shape") as CollisionShape3D
	if _shape == null:
		_shape = CollisionShape3D.new()
		_shape.name = "Shape"
		add_child(_shape)
	var box := BoxShape3D.new()
	box.size = _footprint()
	_shape.shape = box
	_shape.position = Vector3.UP * (_footprint().y * 0.5)


func _build_visual() -> void:
	_visual = get_node_or_null(^"Visual") as Node3D
	if _visual != null:
		_visual.queue_free()
	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)
	var bill := BoxMesh.new()
	bill.size = Vector3(0.155, 0.065, 0.32 * 0.5)
	var band := BoxMesh.new()
	band.size = Vector3(0.05, 0.068, 0.32 * 0.5 + 0.004)
	# One mesh per stack (two bill shades and the band, three draws), not two
	# MeshInstances per bundle: a bank holds dozens of stacks in view.
	var mats := _shared_materials()
	var tools: Array[SurfaceTool] = []
	for mat: StandardMaterial3D in mats:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		st.set_material(mat)
		tools.append(st)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(String(name))
	for layer in layers:
		for c in columns:
			for r in rows:
				var x := (float(c) - float(columns - 1) * 0.5) * 0.17
				var z := (float(r) - float(rows - 1) * 0.5) * 0.17
				var y := 0.0325 + float(layer) * 0.068
				var at := Vector3(x, y, z) + Vector3(
					rng.randf_range(-0.006, 0.006), 0.0, rng.randf_range(-0.006, 0.006))
				var xf := Transform3D(Basis(Vector3.UP, rng.randf_range(-0.08, 0.08)), at)
				tools[(layer + c + r) % 2].append_from(bill, 0, xf)
				tools[2].append_from(band, 0, xf)
	var mesh := ArrayMesh.new()
	for st: SurfaceTool in tools:
		st.commit(mesh)
	var mi := MeshInstance3D.new()
	mi.name = "Bundles"
	mi.mesh = mesh
	_visual.add_child(mi)


## Bill, dark bill and band materials, shared by every stack.
static func _shared_materials() -> Array[StandardMaterial3D]:
	if _materials.is_empty():
		for row: Array in [[BILL_GREEN, 0.85], [BILL_DARK, 0.85], [BAND, 0.6]]:
			var mat := StandardMaterial3D.new()
			mat.albedo_color = row[0]
			mat.roughness = row[1]
			_materials.append(mat)
	return _materials
