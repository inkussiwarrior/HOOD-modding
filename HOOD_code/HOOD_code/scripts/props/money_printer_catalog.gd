class_name MoneyPrinterCatalog
extends RefCounted

## Sizes, daily caps, and rack layouts for money printers.
## Any rack holds any printer; only shelf count differs (2 / 4 / 6).
## Printers draw watts from a live circuit; a rack powers every shelf it has.

const GROUP_PRINTER := &"money_printer"
const GROUP_SLOT := &"money_printer_slot"
const GROUP_RACK := &"money_printer_rack"
const REACH := 4.2

const SIZE_SMALL := &"small"
const SIZE_MEDIUM := &"medium"
const SIZE_LARGE := &"large"

const PRINTER_SMALL := &"money_printer_small"
const PRINTER_MEDIUM := &"money_printer_medium"
const PRINTER_LARGE := &"money_printer_large"
const RACK_SMALL := &"money_printer_rack_small"
const RACK_MEDIUM := &"money_printer_rack_medium"
const RACK_LARGE := &"money_printer_rack_large"

## A printer's front (its lights and panel) in the printer's own space: the
## emissive faces of every MoneyPrinter_*.glb point down -X. A mounted
## printer sits on its Slot marker, so it faces the marker's basis times this
## ([method MoneyPrinterRack.printer_facing]).
const PRINTER_FRONT := Vector3(-1.0, 0.0, 0.0)

## Imported racks share one shelf pitch (small height / 2).
const SHELF_PITCH := 0.4215
const SHELF_Y0 := 0.05


static func is_printer(id: StringName) -> bool:
	return id == PRINTER_SMALL or id == PRINTER_MEDIUM or id == PRINTER_LARGE


## Accepts `small` / `medium` / `large`, full item ids, or empty / none.
static func resolve_printer_id(raw: String) -> StringName:
	var s := raw.strip_edges().to_lower().replace(" ", "_")
	if s.is_empty() or s == "none" or s == "empty":
		return &""
	if s.begins_with("money_printer_"):
		s = s.substr("money_printer_".length())
	match s:
		"small", "s":
			return PRINTER_SMALL
		"medium", "m", "med":
			return PRINTER_MEDIUM
		"large", "l", "big", "huge":
			return PRINTER_LARGE
		_:
			var full := StringName("money_printer_%s" % s)
			return full if is_printer(full) else &""


static func is_rack(id: StringName) -> bool:
	return id == RACK_SMALL or id == RACK_MEDIUM or id == RACK_LARGE


static func printer_ids() -> Array[StringName]:
	return [PRINTER_SMALL, PRINTER_MEDIUM, PRINTER_LARGE]


static func size_of(id: StringName) -> StringName:
	match id:
		PRINTER_SMALL:
			return SIZE_SMALL
		PRINTER_MEDIUM:
			return SIZE_MEDIUM
		PRINTER_LARGE:
			return SIZE_LARGE
		_:
			return &""


static func daily_cap(id: StringName) -> int:
	match id:
		PRINTER_SMALL:
			return 75
		PRINTER_MEDIUM:
			return 150
		PRINTER_LARGE:
			return 300
		_:
			return 0


static func printer_watts(id: StringName) -> int:
	match size_of(id):
		SIZE_SMALL:
			return 500
		SIZE_MEDIUM:
			return 800
		SIZE_LARGE:
			return 1000
		_:
			return 0


static func printer_box(id: StringName) -> Vector3:
	match size_of(id):
		SIZE_SMALL:
			return Vector3(0.46, 0.31, 1.47)
		SIZE_MEDIUM:
			return Vector3(0.46, 0.36, 1.64)
		SIZE_LARGE:
			return Vector3(0.78, 0.35, 1.49)
		_:
			return Vector3(0.46, 0.31, 1.47)


static func printer_scene(id: StringName) -> PackedScene:
	match size_of(id):
		SIZE_SMALL:
			return load("res://scenes/props/money_printer_small.tscn") as PackedScene
		SIZE_MEDIUM:
			return load("res://scenes/props/money_printer_medium.tscn") as PackedScene
		SIZE_LARGE:
			return load("res://scenes/props/money_printer_large.tscn") as PackedScene
		_:
			return null


static func printer_model(id: StringName) -> PackedScene:
	match size_of(id):
		SIZE_SMALL:
			return load("res://assets/Furniture/Racks/MoneyPrinter_Small.glb") as PackedScene
		SIZE_MEDIUM:
			return load("res://assets/Furniture/Racks/MoneyPrinter_Medium.glb") as PackedScene
		SIZE_LARGE:
			return load("res://assets/Furniture/Racks/MoneyPrinter_Big.glb") as PackedScene
		_:
			return null


static func shelf_count(kind: StringName) -> int:
	match kind:
		SIZE_MEDIUM:
			return 4
		SIZE_LARGE:
			return 6
		_:
			return 2


static func bay_box(_kind: StringName = &"") -> Vector3:
	return Vector3(0.50, 0.18, 0.70)


static func printer_tint(id: StringName) -> Color:
	match size_of(id):
		SIZE_SMALL:
			return Color(0.22, 0.38, 0.26)
		SIZE_MEDIUM:
			return Color(0.24, 0.30, 0.42)
		SIZE_LARGE:
			return Color(0.18, 0.16, 0.14)
		_:
			return Color(0.28, 0.30, 0.28)


static func rack_kind_of(item_id: StringName) -> StringName:
	match item_id:
		RACK_SMALL:
			return SIZE_SMALL
		RACK_MEDIUM:
			return SIZE_MEDIUM
		RACK_LARGE:
			return SIZE_LARGE
		_:
			return SIZE_SMALL


static func footprint(kind: StringName) -> Vector3:
	match kind:
		SIZE_SMALL:
			return Vector3(0.66, 0.86, 1.60)
		SIZE_MEDIUM:
			return Vector3(0.66, 1.70, 1.60)
		SIZE_LARGE:
			return Vector3(0.66, 2.54, 1.60)
		_:
			return Vector3(0.66, 0.86, 1.60)


## Default slot specs when a scene has no Slot markers.
## Origin is shelf surface, XZ centred. Edit Marker3Ds in the rack scene to override.
static func layout(kind: StringName) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var box := bay_box(kind)
	for i in shelf_count(kind):
		var y := SHELF_Y0 + float(i) * SHELF_PITCH
		out.append(_slot(&"any", Vector3(0.0, y, 0.0), box))
	return out


static func _slot(size: StringName, pos: Vector3, box: Vector3) -> Dictionary:
	return {"size": size, "pos": pos, "box": box}


static func slot_pad_size(_size: StringName = &"") -> Vector3:
	return Vector3(0.48, 0.03, 0.70)


static func rack_from_collider(node: Node) -> Node:
	var n := node
	while n != null:
		if n.is_in_group(GROUP_RACK):
			return n
		n = n.get_parent()
	return null


static func printer_from_collider(node: Node) -> Node:
	if node == null or not is_instance_valid(node):
		return null
	var n := node
	while n != null:
		if n.is_in_group(GROUP_PRINTER):
			return n
		n = n.get_parent()
	return null


static func slot_index_from_collider(node: Node) -> int:
	var n := node
	while n != null:
		if n.has_meta(&"printer_slot"):
			return int(n.get_meta(&"printer_slot"))
		n = n.get_parent()
	return -1
