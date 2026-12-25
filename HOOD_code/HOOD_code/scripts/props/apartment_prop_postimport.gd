@tool
extends EditorScenePostImport

const PropMesh := preload("res://scripts/props/prop_finish.gd")

## Apartment PSX props ship a roughness map we do not sample. Bake roughness
## to 1, kill specular, and delete the extracted roughness PNGs.


func _post_import(scene: Node) -> Object:
	PropMesh.flatten(scene, true)
	_delete_roughness_maps(get_source_file())
	return scene


func _delete_roughness_maps(source: String) -> void:
	if source == "":
		return
	var dir := DirAccess.open(source.get_base_dir())
	if dir == null:
		return
	var doomed: PackedStringArray = PackedStringArray()
	for file: String in dir.get_files():
		var lower := file.to_lower()
		if not lower.contains("roughness"):
			continue
		if lower.ends_with(".png") or lower.ends_with(".png.import") \
				or lower.ends_with(".png.uid"):
			doomed.append(file)
	var removed := 0
	for file: String in doomed:
		if dir.remove(file) == OK:
			removed += 1
	if removed > 0:
		print("ApartmentProps: removed %d roughness file(s) next to %s" % [
			removed, source.get_file()])
