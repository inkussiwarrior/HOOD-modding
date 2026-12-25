class_name HeistOrderCrate
extends StorageContainer

## Planner ORDER drop. One box at the socket; E opens it beside the bag (the
## inventory sheet's loot mode) so the crew can take the gear instead of
## vacuuming loose pickups.

const GROUP := &"heist_order_crate"
const WOOD := Color(0.42, 0.28, 0.16)
const WOOD_DARK := Color(0.28, 0.18, 0.10)
const STENCIL := Color(0.78, 0.62, 0.22)


func _enter_tree() -> void:
	storage_label = "Supply Crate"
	slot_count = 16
	refund_item_id = &""
	_ensure_parts()


func _ready() -> void:
	add_to_group(GROUP)
	collision_layer = 16
	collision_mask = 0
	if inventory != null:
		inventory.shared = true
		inventory.slot_count = slot_count
		inventory._ensure_size(slot_count)
		if has_meta(&"order_items"):
			_stock(get_meta(&"order_items"))
		if not inventory.changed.is_connected(_on_stock_changed):
			inventory.changed.connect(_on_stock_changed)
	_build_visuals()
	if interactable != null:
		interactable.display_name = storage_label
		interactable.verb = "Open"
		interactable.opens_window = &"inventory"
		interactable.visual_root_path = ^"../Visual"
		interactable.max_distance = 2.8
		interactable.punch_on_interact = false
		interactable.refresh_visuals()
		if not interactable.interacted.is_connected(_on_interacted):
			interactable.interacted.connect(_on_interacted)


func is_empty() -> bool:
	if inventory == null:
		return true
	return inventory.total_used_slots() <= 0


func _ensure_parts() -> void:
	if get_node_or_null(^"Inventory") == null:
		var bag := Inventory.new()
		bag.name = "Inventory"
		bag.shared = true
		bag.slot_count = slot_count
		add_child(bag)
	if get_node_or_null(^"Interactable") == null:
		var area := Interactable.new()
		area.name = "Interactable"
		add_child(area)
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(0.72, 0.52, 0.56)
		col.shape = box
		col.position = Vector3.UP * 0.26
		area.add_child(col)
	if get_node_or_null(^"Shape") == null:
		var hull := CollisionShape3D.new()
		hull.name = "Shape"
		var box := BoxShape3D.new()
		box.size = Vector3(0.68, 0.48, 0.52)
		hull.shape = box
		hull.position = Vector3.UP * 0.24
		add_child(hull)


func _stock(items: Variant) -> void:
	if not NetUtil.is_server(self) or inventory == null or typeof(items) != TYPE_DICTIONARY:
		return
	if inventory.total_used_slots() > 0:
		return
	var rows: Array = []
	for id: Variant in items:
		var n := int((items as Dictionary)[id])
		if n <= 0 or StringName(id) == &"":
			continue
		var data := ItemDB.get_item(StringName(id))
		var stack := data.max_stack if data != null else n
		var left := n
		while left > 0:
			var take := mini(left, maxi(1, stack))
			rows.append({"id": String(id), "count": take})
			left -= take
	if not rows.is_empty():
		inventory.from_save_array(rows)


func _on_stock_changed() -> void:
	if Heists != null and Heists.has_method(&"_on_order_crate_changed"):
		Heists.call("_on_order_crate_changed")


func _build_visuals() -> void:
	if get_node_or_null(^"Visual") != null:
		return
	var visual := Node3D.new()
	visual.name = "Visual"
	add_child(visual)
	var body := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.68, 0.48, 0.52)
	body.mesh = mesh
	body.position = Vector3.UP * 0.24
	var mat := StandardMaterial3D.new()
	mat.albedo_color = WOOD
	mat.roughness = 0.9
	body.material_override = mat
	visual.add_child(body)
	var lid := MeshInstance3D.new()
	var lid_mesh := BoxMesh.new()
	lid_mesh.size = Vector3(0.70, 0.06, 0.54)
	lid.mesh = lid_mesh
	lid.position = Vector3(0.0, 0.50, 0.0)
	var lid_mat := StandardMaterial3D.new()
	lid_mat.albedo_color = WOOD_DARK
	lid_mat.roughness = 0.85
	lid.material_override = lid_mat
	visual.add_child(lid)
	var band := MeshInstance3D.new()
	var band_mesh := BoxMesh.new()
	band_mesh.size = Vector3(0.08, 0.50, 0.54)
	band.mesh = band_mesh
	band.position = Vector3(0.0, 0.25, 0.0)
	var band_mat := StandardMaterial3D.new()
	band_mat.albedo_color = STENCIL
	band_mat.roughness = 0.6
	band.material_override = band_mat
	visual.add_child(band)


## The inventory key at the crate opens it like E ([NearbyStorage]).
func inventory_key_opens(player: Node) -> bool:
	return interactable != null and interactable.can_interact(player)
