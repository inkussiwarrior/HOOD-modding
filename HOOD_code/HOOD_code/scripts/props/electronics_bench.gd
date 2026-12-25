class_name ElectronicsBench
extends CraftingTable

## Soldering-and-copper cousin of the starter bench. Splitters and switches
## run here; wire is made on the crafting table.

@export var body_color: Color = Color(0.30, 0.32, 0.36)
@export var frame_color: Color = Color(0.22, 0.24, 0.28)


func _ready() -> void:
	station_id = &"electronics_bench"
	refund_item_id = &"electronics_bench_kit"
	station_label = "Electronics Bench"
	uses_tabletop = false
	super._ready()
	_apply_placeholder_look()


func _apply_placeholder_look() -> void:
	var top := get_node_or_null(^"Top") as MeshInstance3D
	if top != null:
		top.material_override = RetroStyle.material(body_color,
			RetroStyle.TextureKind.PLANKS, Vector2(2.0, 1.0))
	for child: Node in find_children("Leg*", "MeshInstance3D", true, false):
		(child as MeshInstance3D).material_override = RetroStyle.material(
			frame_color, RetroStyle.TextureKind.METAL)
	var mat := get_node_or_null(^"Mat") as MeshInstance3D
	if mat != null:
		mat.material_override = RetroStyle.material(Color(0.16, 0.38, 0.24),
			RetroStyle.TextureKind.GRID, Vector2(3.0, 2.0))
	var board := get_node_or_null(^"Board") as MeshInstance3D
	if board != null:
		board.material_override = RetroStyle.material(Color(0.22, 0.42, 0.28),
			RetroStyle.TextureKind.GRID, Vector2(2.0, 2.0), 0.15)
	var iron := get_node_or_null(^"Iron") as MeshInstance3D
	if iron != null:
		iron.material_override = RetroStyle.material(Color(0.28, 0.30, 0.34),
			RetroStyle.TextureKind.METAL)
	var tip := get_node_or_null(^"Tip") as MeshInstance3D
	if tip != null:
		tip.material_override = RetroStyle.material(Color(0.92, 0.55, 0.22),
			RetroStyle.TextureKind.METAL, Vector2.ONE, 1.2)
	var spool := get_node_or_null(^"Spool") as MeshInstance3D
	if spool != null:
		spool.material_override = RetroStyle.material(Color(0.62, 0.42, 0.18),
			RetroStyle.TextureKind.METAL)
