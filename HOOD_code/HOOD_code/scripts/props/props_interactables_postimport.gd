@tool
extends EditorScenePostImport

## Runs whenever Props_Interactables.blend is reimported. Each mesh becomes a
## placeable WorldProp scene under res://assets/Buildings/Physics_Props/,
## except meshes listed in WorldPropExtractor.SKIP_PHYSICS_SLUGS (dumpster, grinder, ATM).


func _post_import(scene: Node) -> Object:
	var count := WorldPropExtractor.extract_from(scene)
	if count > 0:
		print("[WorldProp] imported %d placeable prop scene(s)" % count)
	return scene
