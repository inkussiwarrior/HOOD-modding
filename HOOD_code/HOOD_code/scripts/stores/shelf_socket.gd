@tool
class_name ShelfSocket
extends Marker3D

## One spot on a [StoreShelf] holding a packed block of one product: up to
## [member pack_max] units (columns x layers x rows deep) at their real size,
## or shrunk to fit [member fit_size] when one unit is bigger than that. The
## block stands on the marker (its bottom at the marker), facing +Z.
##
## The block is a static picture: one [MultiMeshInstance3D] per mesh of the
## product, no physics, no collision. Only a grab box listens for [b]E[/b]
## (or LMB): it spawns one real unit of the product into the hands
## ([CarryController]) and the block shows one fewer. Unpaid unless the crew
## owns the shop; unpaid goods cannot be pocketed until the vendor rings them up.

## What sits here. Empty: the shelf's [member StoreShelf.items] in order.
@export var item: StringName = &"":
	set(value):
		item = value
		_queue_preview()
## Units handed over per grab.
@export_range(1, 50) var count: int = 1
## Largest box (metres) the block may fill.
@export var fit_size: Vector3 = Vector3(0.45, 0.45, 0.4):
	set(value):
		fit_size = value
		_queue_preview()
## Most units the block shows: columns (x), layers (y), rows deep (z).
@export var pack_max: Vector3i = Vector3i(7, 2, 2):
	set(value):
		pack_max = value
		_queue_preview()

## Stock on a shelf stops drawing past this (metres). A shop interior also
## puts its shelves to sleep when nobody is near.
const DRAW_RANGE := 26.0
## Flat goods (steaks, patties, packs) under this height stack higher.
const FLAT_HEIGHT := 0.04
const FLAT_LAYERS := 4
## Spacing between units in a block, as a share of a unit.
const PACK_GAP := 1.04

## Item id + fit -> { "parts": [{mesh, material, rel}], "counts", "scale", "unit" }.
static var _layouts: Dictionary = {}

## Set by the shelf.
var shelf: StoreShelf
var index := -1

var _display: Node3D
var _multimeshes: Array[MultiMesh] = []
var _interact: Interactable
var _shown_item: StringName = &""
var _preview_queued := false


func _queue_preview() -> void:
	if not Engine.is_editor_hint() or not is_inside_tree() or _preview_queued:
		return
	_preview_queued = true
	# Bound method, not a lambda: dropped quietly if this node is freed first.
	_run_preview.call_deferred()


func _run_preview() -> void:
	_preview_queued = false
	var host := get_parent()
	while host != null and not (host is StoreShelf):
		host = host.get_parent()
	if host != null:
		(host as StoreShelf).refresh_preview()


## The item this socket sells (resolved by the shelf).
func stock_item() -> StringName:
	return _shown_item


func is_stocked() -> bool:
	return shelf != null and index >= 0 and shelf.is_available(index) and _shown_item != &""


## Units a full block of [method stock_item] holds (every peer works it out
## the same way from the product's model).
func capacity() -> int:
	var layout := _layout(_shown_item)
	if layout.is_empty():
		return 1
	var n: Vector3i = layout["counts"]
	return clampi(n.x * n.y * n.z, 1, 255)


## Slot fields a unit from here carries: the unpaid tag, unless the crew owns
## the shop.
func unpaid_extra() -> Dictionary:
	if shelf == null:
		return {}
	var tag := shelf.unpaid_tag()
	return {} if tag == "" else {"unpaid": tag}


## Server: hand one grab's worth to [param player] (checked by [CarryController]).
func server_take(player: Player) -> bool:
	if shelf == null or player == null:
		return false
	return shelf.server_take(index, player)


## Every peer: this socket sells [param id], whether or not it is drawn.
func assign(id: StringName) -> void:
	if id != _shown_item:
		_shown_item = id
		release()


## Frees the block and the grab box (the product changed). The item stays
## assigned, so the shelf still knows what is for sale here.
func release() -> void:
	# Untyped on purpose: a freed node in a typed array literal logs an error.
	for node: Variant in [_display, _interact]:
		if is_instance_valid(node):
			(node as Node).queue_free()
	_display = null
	_interact = null
	_multimeshes.clear()


## Every peer: draw [param id] with [param units] of the block left.
func show_item(id: StringName, units: int) -> void:
	assign(id)
	if _display == null:
		_rebuild()
	for mm: MultiMesh in _multimeshes:
		mm.visible_instance_count = clampi(units, 0, mm.instance_count)
	if _display != null:
		_display.visible = units > 0
	if _interact != null:
		_interact.collision_layer = 8 if units > 0 and not Engine.is_editor_hint() else 0


func _rebuild() -> void:
	release()
	var layout := _layout(_shown_item)
	if layout.is_empty():
		return
	var n: Vector3i = layout["counts"]
	var s: float = layout["scale"]
	var unit: AABB = layout["unit"]
	var step := unit.size * s * PACK_GAP
	var block := Vector3(step.x * n.x, step.y * n.y, step.z * n.z)
	_display = Node3D.new()
	_display.name = "Display"
	add_child(_display)
	# Unit placement: centred across and deep, standing on the marker.
	var lift := Transform3D(Basis.from_scale(Vector3.ONE * s),
		-Vector3(unit.get_center().x, unit.position.y, unit.get_center().z) * s)
	for part: Dictionary in layout["parts"]:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = part["mesh"]
		mm.instance_count = n.x * n.y * n.z
		var k := 0
		# Front row first, bottom layer first, so taken units leave from the
		# back top (visible_instance_count trims from the end).
		for iz in n.z:
			for iy in n.y:
				for ix in n.x:
					var at := Vector3(
						(float(ix) - float(n.x - 1) * 0.5) * step.x,
						float(iy) * step.y,
						(float(n.z - 1) * 0.5 - float(iz)) * step.z)
					mm.set_instance_transform(k, Transform3D(Basis.IDENTITY, at) * lift * (part["rel"] as Transform3D))
					k += 1
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.material_override = part["material"]
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = DRAW_RANGE
		mmi.visibility_range_end_margin = 2.0
		_display.add_child(mmi)
		_multimeshes.append(mm)
	if Engine.is_editor_hint():
		return
	var data := ItemDB.get_item(_shown_item)
	_interact = Interactable.new()
	_interact.name = "Grab"
	_interact.display_name = data.display_name if data != null else "Item"
	_interact.verb = "Take"
	_interact.prompt_key = "E"
	_interact.max_distance = 2.8
	_interact.sound_on_interact = &""
	_interact.punch_on_interact = false
	_interact.visual_root_path = ^"../Display"
	_interact.prompt_provider = _prompt
	_interact.interacted.connect(_on_interacted)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(maxf(block.x, 0.18), maxf(block.y, 0.12), maxf(block.z, 0.18))
	shape.shape = box
	shape.position = Vector3(0.0, box.size.y * 0.5, 0.0)
	_interact.add_child(shape)
	add_child(_interact)


## Server: E on the block puts one unit in the hands.
func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p != null and p.carry != null:
		p.carry.server_take_shelf(self)


func _prompt(player: Node) -> String:
	var data := ItemDB.get_item(_shown_item)
	var label := data.display_name if data != null else "Item"
	if count > 1:
		label += " x%d" % count
	var unpaid := shelf != null and shelf.unpaid_tag() != ""
	if _interact != null:
		_interact.marker_hollow = unpaid
	if unpaid:
		label += "  ·  %s" % GameState.format_money(shelf.price_of(_shown_item) * count)
	var p := player as Player
	if p != null and p.is_pushing_cart():
		return "Put %s in the cart" % label
	if p != null and p.carry != null and p.carry.grab_verdict(self) == CarryController.Grab.FULL:
		return CarryController.grab_prompt(p, self, label)
	return "Take %s" % label


# --------------------------------------------------------------------------
# Block layout (shared by every socket showing the same product)
# --------------------------------------------------------------------------

## How a block of [param id] is built inside [member fit_size]: the product's
## meshes, how many units fit each way at real size (capped at
## [member pack_max]) and the scale (below 1 only when one unit is too big).
func _layout(id: StringName) -> Dictionary:
	if id == &"":
		return {}
	var key := "%s|%s|%s" % [id, fit_size, pack_max]
	if _layouts.has(key):
		return _layouts[key]
	var parts := _product_parts(id)
	if parts.is_empty():
		return {}
	var unit := AABB()
	var first := true
	for part: Dictionary in parts:
		var box: AABB = (part["rel"] as Transform3D) * (part["mesh"] as Mesh).get_aabb()
		unit = box if first else unit.merge(box)
		first = false
	var size := unit.size.max(Vector3(0.01, 0.005, 0.01))
	var room := fit_size.max(Vector3(0.02, 0.02, 0.02))
	var layers := FLAT_LAYERS if size.y < FLAT_HEIGHT else pack_max.y
	var n := Vector3i(
		clampi(int(room.x / (size.x * PACK_GAP)), 1, maxi(pack_max.x, 1)),
		clampi(int(room.y / (size.y * PACK_GAP)), 1, maxi(layers, 1)),
		clampi(int(room.z / (size.z * PACK_GAP)), 1, maxi(pack_max.z, 1)))
	var s := minf(1.0, minf(room.x / (size.x * PACK_GAP * n.x),
		minf(room.y / (size.y * PACK_GAP * n.y), room.z / (size.z * PACK_GAP * n.z))))
	var layout := {"parts": parts, "counts": n, "scale": s, "unit": unit}
	_layouts[key] = layout
	return layout


## The product's meshes with their transforms inside the model and the
## material each one draws with.
static func _product_parts(id: StringName) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var data := item_data(id)
	if data == null:
		return out
	var model := Placeholder.drop_visual_for(data)
	if model != null:
		out = _parts_of(model)
		model.free()
	if out.is_empty():
		# A look built at run time (or none at all) still sells as its box:
		# a block that draws nothing showed stock nobody could see or take.
		model = Placeholder.packaged_box(data, Placeholder.KIT_BOX)
		out = _parts_of(model)
		model.free()
	return out


## Every visible mesh under [param model] with its transform inside the model
## and its material.
static func _parts_of(model: Node3D) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var stack: Array[Node] = [model]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.visible:
			continue
		var rel := mi.transform
		var up := mi.get_parent()
		while up != null:
			if up is Node3D:
				rel = (up as Node3D).transform * rel
			if up == model:
				break
			up = up.get_parent()
		if mi == model:
			rel = mi.transform
		var mesh := mi.mesh
		var override := mi.material_override
		if override == null:
			# Per-surface overrides ride on a private copy of the mesh.
			var copied := false
			for s in mesh.get_surface_count():
				var mat := mi.get_surface_override_material(s)
				if mat == null:
					continue
				if not copied:
					mesh = mesh.duplicate()
					copied = true
				mesh.surface_set_material(s, mat)
		out.append({"mesh": mesh, "material": override, "rel": rel})
	return out


## Item lookup that also works in the editor, where ItemDB is not running.
static func item_data(id: StringName) -> ItemData:
	if id == &"":
		return null
	if not Engine.is_editor_hint():
		return ItemDB.get_item(id)
	var path := "res://resources/items/%s.tres" % String(id)
	return load(path) as ItemData if ResourceLoader.exists(path) else null
