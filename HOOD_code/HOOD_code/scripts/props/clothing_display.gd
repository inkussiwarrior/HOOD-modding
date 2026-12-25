extends Node3D

## Shop display: dresses every clothing model under this node the way a worn
## piece is dressed ([method CharacterVisual.finish_worn_materials]). Clothing
## GLBs import with their shared photo-sheet material
## ([constant ClothingCatalog.MATERIAL_DIR]); this is the runtime fallback that
## puts it on a surface the import left bare, so nothing shows plain white.


func _ready() -> void:
	for child: Node in get_children():
		CharacterVisual.finish_worn_materials(child, Color.WHITE)
