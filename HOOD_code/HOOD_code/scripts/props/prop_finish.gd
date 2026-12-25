class_name PropFinish
extends RefCounted

## PSX furniture does not use roughness maps. Imported materials are forced
## fully rough, with specular off, so the albedo reads flat.


static func flatten(root: Node, mutate: bool = false) -> void:
	if root == null:
		return
	if root is MeshInstance3D:
		_flatten_mesh(root as MeshInstance3D, mutate)
	for child: Node in root.get_children():
		flatten(child, mutate)


static func _flatten_mesh(mi: MeshInstance3D, mutate: bool) -> void:
	if mi.material_override is BaseMaterial3D and not _is_glass(mi.material_override):
		mi.material_override = _flat(mi.material_override, mutate)
	if mi.mesh == null:
		return
	for i in mi.mesh.get_surface_count():
		var mat := mi.mesh.surface_get_material(i)
		var active := mi.get_active_material(i)
		if active != null:
			mat = active
		if mat is BaseMaterial3D and not _is_glass(mat):
			if mutate:
				_flat(mat, true)
			else:
				mi.set_surface_override_material(i, _flat(mat, false))


static func _flat(mat: Material, mutate: bool) -> Material:
	var bm := mat as BaseMaterial3D
	if bm == null:
		return mat
	if not mutate and bm.roughness >= 0.999 \
			and bm.roughness_texture == null \
			and bm.specular_mode == BaseMaterial3D.SPECULAR_DISABLED:
		return mat
	var patched := bm
	if not mutate:
		patched = bm.duplicate() as BaseMaterial3D
		patched.resource_local_to_scene = true
	patched.roughness = 1.0
	patched.roughness_texture = null
	patched.metallic_texture = null
	patched.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	patched.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	return patched


static func _is_glass(mat: Material) -> bool:
	if mat == null:
		return false
	if String(mat.resource_name).to_lower().contains("glass"):
		return true
	var bm := mat as BaseMaterial3D
	if bm == null:
		return false
	return bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and bm.metallic > 0.3
