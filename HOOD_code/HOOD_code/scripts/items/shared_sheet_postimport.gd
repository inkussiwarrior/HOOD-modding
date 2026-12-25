@tool
extends EditorScenePostImport

## GLBs from one Blender atlas all share the same sheet. Godot's default
## extract writes `{model}_Sheet_*.png` next to every GLB. This remaps
## materials to the already-imported sheet and deletes those copies.
##
## Pair with `gltf/embedded_image_handling=0` (Discard All Textures) so a
## reimport never extracts the atlas again.
##
## Canonical sheets are `Sheet_*.png` next to the models (for example
## `Sheet_Canabiss.png`) or `res://assets/Buildings/*_Sheet_*.png`.

const SEARCH_ROOT := "res://assets"
const ITEMS_DEFAULT_SHEET := "res://assets/Buildings/General_Items_Sheet_GeneralItems.png"
## The one atlas every wearable (hats, jackets, hoodies, vests, masks) is
## painted on. There is exactly one copy in the project.
const ARMOR_SHEET := "res://assets/Clothing/Sheet_Armor.png"
## Folder prefix -> sheet for models whose textures are discarded on import.
const FOLDER_SHEETS: Dictionary = {
	"res://assets/Clothing/": ARMOR_SHEET,
	"res://assets/Armors/": ARMOR_SHEET,
}
## Exact folder -> sheet, not applied to subfolders (the kitchen's Fridge/
## folder has its own textures).
const DIRECT_FOLDER_SHEETS: Dictionary = {
	"res://assets/Furniture/KITCHEN": "res://assets/Furniture/KITCHEN/atlas.png",
	# These GLBs point at ../textures/atlas.png, which is not where the sheet lives.
	"res://assets/Furniture/GasStation": "res://assets/Furniture/GasStation/Textures/atlas.png",
	"res://assets/Furniture/GroceryStore": "res://assets/Furniture/GroceryStore/Textures/atlas.png",
}

const _TEX_PROPS: PackedStringArray = [
	"albedo_texture",
	"metallic_texture",
	"roughness_texture",
	"emission_texture",
	"normal_texture",
	"orm_texture",
	"ao_texture",
	"heightmap_texture",
	"refraction_texture",
	"detail_albedo",
	"detail_normal",
]


func _post_import(scene: Node) -> Object:
	apply_to(scene, get_source_file())
	return scene


func apply_to(scene: Node, source: String) -> void:
	var sheet := _sheet_for(scene, source)
	if sheet == null:
		return
	_apply_sheet(scene, sheet)
	_remove_extracts(source, sheet.resource_path)


func _sheet_for(scene: Node, source: String) -> Texture2D:
	var keys: Dictionary = {}
	_collect_sheet_keys(scene, keys)
	for leftover: String in _sibling_extracts(source):
		var key := _sheet_key(leftover.get_file())
		if key != "":
			keys[key] = true
	var resolved: Dictionary = {}
	for key: String in keys.keys():
		var found := _canonical_sheet(String(key), source)
		if found != "":
			resolved[found] = true
	var path := ""
	if resolved.size() == 1:
		path = String(resolved.keys()[0])
	elif resolved.size() > 1:
		# Model uses more than one atlas (e.g. Canabis_Light). Leave it alone.
		return null
	if path == "":
		if source.get_file().get_basename().ends_with("DryRack"):
			path = ITEMS_DEFAULT_SHEET
		else:
			path = _local_canonical_sheet(source)
	if path == "":
		path = _folder_default_sheet(source)
	if path == "" and source.to_lower().contains("/items/"):
		path = ITEMS_DEFAULT_SHEET
	if path == "" or not ResourceLoader.exists(path):
		if not path.is_empty():
			push_warning("SharedSheet: missing %s" % path)
		return null
	var tex := load(path) as Texture2D
	if tex == null:
		push_warning("SharedSheet: could not load %s" % path)
	return tex


func _folder_default_sheet(source: String) -> String:
	var folder := source.get_base_dir()
	if DIRECT_FOLDER_SHEETS.has(folder):
		return String(DIRECT_FOLDER_SHEETS[folder])
	for prefix: String in FOLDER_SHEETS:
		if source.begins_with(prefix):
			return String(FOLDER_SHEETS[prefix])
	return ""


## True when a shared sheet already exists for any of these extracted file
## names (`Fedora_Sheet_Armor.png` -> `Sheet_Armor.png`). The import plugin uses
## it to decide whether a freshly extracted copy is redundant.
func has_canonical_for(source: String, extract_files: PackedStringArray) -> bool:
	for file: String in extract_files:
		var key := _sheet_key(file)
		if key != "" and _canonical_sheet(key, source) != "":
			return true
	return _folder_default_sheet(source) != "" \
		and ResourceLoader.exists(_folder_default_sheet(source))


func _collect_sheet_keys(node: Node, keys: Dictionary) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		_collect_from_material(mi.material_override, keys)
		if mi.mesh != null:
			for i in mi.mesh.get_surface_count():
				_collect_from_material(mi.get_active_material(i), keys)
	for child: Node in node.get_children():
		_collect_sheet_keys(child, keys)


func _collect_from_material(mat: Material, keys: Dictionary) -> void:
	if mat == null:
		return
	if mat is BaseMaterial3D:
		for prop: String in _TEX_PROPS:
			var tex: Variant = (mat as BaseMaterial3D).get(prop)
			if tex is Texture2D:
				var key := _sheet_key((tex as Texture2D).resource_path.get_file())
				if key != "":
					keys[key] = true
	elif mat is ShaderMaterial:
		var sm := mat as ShaderMaterial
		if sm.shader == null:
			return
		for info: Dictionary in sm.shader.get_shader_uniform_list():
			var value: Variant = sm.get_shader_parameter(String(info.get("name", "")))
			if value is Texture2D:
				var key := _sheet_key((value as Texture2D).resource_path.get_file())
				if key != "":
					keys[key] = true


func _apply_sheet(node: Node, sheet: Texture2D) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.material_override is Material:
			mi.material_override = _patched_material(mi.material_override, sheet)
		if mi.mesh != null:
			for i in mi.mesh.get_surface_count():
				var mat := mi.get_active_material(i)
				if mat == null:
					continue
				mi.set_surface_override_material(i, _patched_material(mat, sheet))
	for child: Node in node.get_children():
		_apply_sheet(child, sheet)


func _patched_material(mat: Material, sheet: Texture2D) -> Material:
	if _is_glass_material(mat):
		return _glass_material(mat)
	var patched := mat
	if not patched.resource_local_to_scene:
		patched = mat.duplicate()
		patched.resource_local_to_scene = true
	if patched is BaseMaterial3D:
		var bm := patched as BaseMaterial3D
		bm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		if bm.albedo_texture == null or _sheet_key(bm.albedo_texture.resource_path.get_file()) != "":
			bm.albedo_texture = sheet
		for prop: String in _TEX_PROPS:
			if prop == "albedo_texture":
				continue
			var tex: Variant = bm.get(prop)
			if tex is Texture2D and _is_extract((tex as Texture2D).resource_path):
				bm.set(prop, sheet)
	elif patched is ShaderMaterial:
		var sm := patched as ShaderMaterial
		if sm.shader != null:
			for info: Dictionary in sm.shader.get_shader_uniform_list():
				var pname := String(info.get("name", ""))
				var value: Variant = sm.get_shader_parameter(pname)
				if value is Texture2D and (
					(value as Texture2D).resource_path.is_empty()
					or _sheet_key((value as Texture2D).resource_path.get_file()) != ""
				):
					sm.set_shader_parameter(pname, sheet)
	return patched


func _is_glass_material(mat: Material) -> bool:
	if mat == null:
		return false
	if String(mat.resource_name).to_lower().contains("glass"):
		return true
	var bm := mat as BaseMaterial3D
	if bm == null:
		return false
	# Blender glass (M_HalfGlass) has no albedo map; discard-import leaves it
	# untextured, metallic, and alpha-blended. Do not stamp the atlas on it.
	return bm.albedo_texture == null \
		and bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED \
		and bm.metallic > 0.3


func _glass_material(mat: Material) -> Material:
	var patched := mat
	if not patched.resource_local_to_scene:
		patched = mat.duplicate()
		patched.resource_local_to_scene = true
	var bm := patched as BaseMaterial3D
	if bm == null:
		return patched
	bm.albedo_texture = null
	bm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bm.cull_mode = BaseMaterial3D.CULL_DISABLED
	bm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	if bm.albedo_color.a >= 0.98:
		bm.albedo_color.a = 0.44
	return patched


func _canonical_sheet(sheet_file: String, source: String = "") -> String:
	if sheet_file == "":
		return ""
	if source != "":
		var local := source.get_base_dir().path_join(sheet_file)
		if FileAccess.file_exists(local) and not _is_extract(local):
			return local
	var matches: PackedStringArray = []
	_scan_sheets(SEARCH_ROOT, sheet_file, matches)
	var best := ""
	for path: String in matches:
		if _is_extract(path):
			continue
		if path.begins_with("res://assets/Buildings/"):
			return path
		if best == "":
			best = path
	return best


func _local_canonical_sheet(source: String) -> String:
	if source == "":
		return ""
	var dir_path := source.get_base_dir()
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return ""
	for file: String in dir.get_files():
		if not file.begins_with("Sheet_") or not file.ends_with(".png"):
			continue
		var path := dir_path.path_join(file)
		if not _is_extract(path):
			return path
	return ""


func _scan_sheets(dir_path: String, sheet_file: String, matches: PackedStringArray) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name.begins_with("."):
			name = dir.get_next()
			continue
		var path := dir_path.path_join(name)
		if dir.current_is_dir():
			_scan_sheets(path, sheet_file, matches)
		elif name == sheet_file or name.ends_with("_" + sheet_file):
			matches.append(path)
		name = dir.get_next()
	dir.list_dir_end()


func _sheet_key(file_name: String) -> String:
	var idx := file_name.find("_Sheet_")
	if idx >= 0:
		return file_name.substr(idx + 1)
	if file_name.begins_with("Sheet_") and file_name.ends_with(".png"):
		return file_name
	return ""


func _is_extract(path: String) -> bool:
	var file := path.get_file()
	var idx := file.find("_Sheet_")
	if idx < 0:
		return false
	var prefix := file.substr(0, idx)
	return FileAccess.file_exists(path.get_base_dir().path_join(prefix + ".glb"))


func _sibling_extracts(source: String) -> PackedStringArray:
	var out: PackedStringArray = []
	var dir_path := source.get_base_dir()
	var base := source.get_file().get_basename()
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	for file: String in dir.get_files():
		if file.begins_with(base + "_Sheet_") and file.ends_with(".png"):
			out.append(dir_path.path_join(file))
	return out


func _remove_extracts(source: String, sheet_path: String) -> void:
	if source == "":
		return
	var dir_path := source.get_base_dir()
	var base := source.get_file().get_basename()
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	var removed := 0
	for file: String in dir.get_files():
		if not file.begins_with(base + "_Sheet_"):
			continue
		if not (
			file.ends_with(".png")
			or file.ends_with(".png.import")
			or file.ends_with(".png.uid")
		):
			continue
		if dir.remove(file) == OK:
			removed += 1
	var sheet_name := sheet_path.get_file()
	if sheet_name == "":
		sheet_name = "shared sheet"
	if removed > 0:
		print("SharedSheet: %s → %s (%d extract(s) removed)" % [
			source.get_file(), sheet_name, removed
		])
	else:
		print("SharedSheet: %s → %s" % [source.get_file(), sheet_name])
