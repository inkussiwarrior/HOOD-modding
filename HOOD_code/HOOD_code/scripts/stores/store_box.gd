class_name StoreBox
extends WorldProp

## A box of shop stock from a Stock.gom order. Hands only: grab it (LMB) out
## of the van and throw it onto one of the store's [StoreShelf]s to restock.
## Spawned by [Stores] through the prop spawner (kind `store_box`), so it has
## the same path and payload on every peer. Never saved: [Stores] rebuilds
## the van load from its own order state.

const SIZE := Vector3(0.52, 0.36, 0.4)

var business: StringName = &""
var product: StringName = &""
var units := 0


func configure(data: Dictionary) -> void:
	business = StringName(data.get("business", &""))
	product = StringName(data.get("product", &""))
	units = int(data.get("units", 0))
	var row := StoreCatalog.product(business, product)
	# `job` boxes are jobs.n3t deliveries ([Jobs]); no shelf takes them.
	display_name = "Delivery Box" if business == &"job" else "%s Box" % String(row.get("name", "Stock"))
	_build()


func _ready() -> void:
	super._ready()
	remove_from_group(&"world_prop")
	set_meta(&"quest_no_save", true)


func _build() -> void:
	var visual := Node3D.new()
	visual.name = "Visual"
	add_child(visual)
	# The same cardboard box as kits on a shelf, with the product printed on it.
	visual.add_child(Placeholder.packaged_box(ItemDB.get_item(product), SIZE))
	for side: float in [1.0, -1.0]:
		var label := Label3D.new()
		label.text = display_name.trim_suffix(" Box").to_upper()
		label.font_size = 18
		label.pixel_size = 0.0022
		label.outline_size = 0
		label.modulate = Color(0.14, 0.1, 0.07)
		label.position = Vector3(0.0, -SIZE.y * 0.42, side * (SIZE.z * 0.5 + 0.004))
		label.rotation.y = 0.0 if side > 0.0 else PI
		label.double_sided = false
		visual.add_child(label)
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var shape := BoxShape3D.new()
	shape.size = SIZE
	col.shape = shape
	add_child(col)
