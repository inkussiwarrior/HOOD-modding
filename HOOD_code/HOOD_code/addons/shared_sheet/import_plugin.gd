@tool
extends EditorScenePostImportPlugin

const POSTIMPORT := preload("res://scripts/items/shared_sheet_postimport.gd")


func _post_process(scene: Node) -> void:
	var extracts: PackedStringArray = []
	_collect_extracts(scene, extracts)
	if extracts.is_empty():
		return
	var source := _source_from_extracts(extracts)
	if source == "":
		return
	var hook: EditorScenePostImport = POSTIMPORT.new()
	var files := PackedStringArray()
	for path: String in extracts:
		files.append(path.get_file())
	# A shared sheet may sit next to the model (Sheet_Canabiss.png) or live
	# once for the whole project (Sheet_Armor.png). Either way the per-model
	# `{model}_Sheet_*.png` extract is redundant.
	if not _folder_has_canonical_sheet(extracts[0].get_base_dir()) \
			and not hook.has_canonical_for(source, files):
		return
	hook.apply_to(scene, source)


func _collect_extracts(node: Node, extracts: PackedStringArray) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		_collect_from_material(mi.material_override, extracts)
		if mi.mesh != null:
			for i in mi.mesh.get_surface_count():
				_collect_from_material(mi.get_active_material(i), extracts)
	for child: Node in node.get_children():
		_collect_extracts(child, extracts)


func _collect_from_material(mat: Material, extracts: PackedStringArray) -> void:
	if mat == null:
		return
	if mat is BaseMaterial3D:
		var tex := (mat as BaseMaterial3D).albedo_texture
		if tex is Texture2D:
			_maybe_add_extract((tex as Texture2D).resource_path, extracts)
	elif mat is ShaderMaterial:
		var sm := mat as ShaderMaterial
		if sm.shader == null:
			return
		for info: Dictionary in sm.shader.get_shader_uniform_list():
			var value: Variant = sm.get_shader_parameter(String(info.get("name", "")))
			if value is Texture2D:
				_maybe_add_extract((value as Texture2D).resource_path, extracts)


func _maybe_add_extract(path: String, extracts: PackedStringArray) -> void:
	var file := path.get_file()
	if file.find("_Sheet_") < 0 or not file.ends_with(".png"):
		return
	if extracts.has(path):
		return
	extracts.append(path)


func _folder_has_canonical_sheet(dir_path: String) -> bool:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return false
	for file: String in dir.get_files():
		if file.begins_with("Sheet_") and file.ends_with(".png"):
			return true
	return false


func _source_from_extracts(extracts: PackedStringArray) -> String:
	for path: String in extracts:
		var file := path.get_file()
		var idx := file.find("_Sheet_")
		if idx < 0:
			continue
		var glb := path.get_base_dir().path_join(file.substr(0, idx) + ".glb")
		if FileAccess.file_exists(glb):
			return glb
	return ""
