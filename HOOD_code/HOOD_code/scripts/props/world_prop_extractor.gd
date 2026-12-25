class_name WorldPropExtractor
extends RefCounted

## Turns each mesh in a clutter blend into a placeable WorldProp scene
## under res://assets/Buildings/Physics_Props/.

const PROP_DIR := "res://assets/Buildings/Physics_Props"
const SCRIPT_PATH := "res://scripts/props/world_prop.gd"
## Meshes that have their own static scenes (storage, not throwable clutter).
const SKIP_PHYSICS_SLUGS: PackedStringArray = [
	"prop_interactible_gagbge_dumpster",
	"prop_interactible_garbage_grinder",
	"prop_interactible_a_t_m",
]


static func extract_from(root: Node) -> int:
	if root == null:
		return 0
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(PROP_DIR))
	var count := 0
	var keep: Dictionary = {}
	var meshes: Array[MeshInstance3D] = []
	if root is MeshInstance3D:
		meshes.append(root as MeshInstance3D)
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		if node is MeshInstance3D:
			meshes.append(node as MeshInstance3D)
	for mi: MeshInstance3D in meshes:
		if mi.mesh == null:
			continue
		if _mesh_size(mi).length() < 0.05:
			continue
		var slug := slug_from_name(mi.name)
		keep[slug] = true
		if _skip_physics(mi.name, slug):
			_save_mesh_only(mi)
			continue
		if _save_prop(mi):
			count += 1
	_prune_stale(keep)
	return count


static func _skip_physics(raw_name: String, slug: String) -> bool:
	if SKIP_PHYSICS_SLUGS.has(slug):
		return true
	var key := raw_name.to_lower().replace("_", "")
	return key.contains("dumpster") or key.contains("garbagegrinder") \
			or key.contains("atm")


static func _save_mesh_only(src: MeshInstance3D) -> void:
	var slug := slug_from_name(src.name)
	var mesh_path := "%s/%s_mesh.res" % [PROP_DIR, slug]
	var err := ResourceSaver.save(src.mesh, mesh_path)
	if err != OK:
		push_warning("WorldPropExtractor: could not save %s (%d)" % [mesh_path, err])
	var dir := DirAccess.open(PROP_DIR)
	if dir != null:
		_remove_generated(dir, "%s.tscn" % slug)


static func _save_prop(src: MeshInstance3D) -> bool:
	var slug := slug_from_name(src.name)
	var mesh_path := "%s/%s_mesh.res" % [PROP_DIR, slug]
	var scene_path := "%s/%s.tscn" % [PROP_DIR, slug]
	var err := ResourceSaver.save(src.mesh, mesh_path)
	if err != OK:
		push_warning("WorldPropExtractor: could not save %s (%d)" % [mesh_path, err])
		return false

	var body := RigidBody3D.new()
	body.name = src.name
	body.collision_layer = 16
	body.collision_mask = 83
	body.continuous_cd = false
	var script := load(SCRIPT_PATH)
	if script != null:
		body.set_script(script)
	body.set("display_name", display_name_of(src.name))

	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = load(mesh_path) as Mesh
	for i in src.get_surface_override_material_count():
		mi.set_surface_override_material(i, src.get_surface_override_material(i))
	body.add_child(mi)
	mi.owner = body

	var col := CollisionShape3D.new()
	col.name = "Shape"
	var convex := src.mesh.create_convex_shape(true, true)
	if convex != null:
		col.shape = convex
	else:
		var box := BoxShape3D.new()
		box.size = src.mesh.get_aabb().size
		col.shape = box
		col.position = src.mesh.get_aabb().get_center()
	body.add_child(col)
	col.owner = body

	var scene := PackedScene.new()
	err = scene.pack(body)
	body.free()
	if err != OK:
		push_warning("WorldPropExtractor: could not pack %s (%d)" % [scene_path, err])
		return false
	err = ResourceSaver.save(scene, scene_path)
	if err != OK:
		push_warning("WorldPropExtractor: could not save %s (%d)" % [scene_path, err])
		return false
	print("[WorldProp] %s -> %s" % [src.name, scene_path])
	return true


static func _prune_stale(keep: Dictionary) -> void:
	var dir := DirAccess.open(PROP_DIR)
	if dir == null:
		return
	for file: String in dir.get_files():
		var slug := ""
		if file.ends_with("_mesh.res"):
			slug = file.trim_suffix("_mesh.res")
		elif file.ends_with(".tscn"):
			slug = file.trim_suffix(".tscn")
		else:
			continue
		# Hand-made scenes (trash bags, ...) share this folder: never prune them.
		if file.ends_with(".tscn") and not _is_generated(PROP_DIR.path_join(file)):
			continue
		if file.ends_with(".tscn") and SKIP_PHYSICS_SLUGS.has(slug):
			_remove_generated(dir, file)
			print("[WorldProp] skipped physics scene %s/%s" % [PROP_DIR, file])
			continue
		if keep.has(slug):
			continue
		_remove_generated(dir, file)
		print("[WorldProp] removed stale %s/%s" % [PROP_DIR, file])


## True when the scene was written by _save_prop (its script is world_prop.gd).
static func _is_generated(scene_path: String) -> bool:
	var text := FileAccess.get_file_as_string(scene_path)
	return text.contains('path="%s"' % SCRIPT_PATH)


static func _remove_generated(dir: DirAccess, file: String) -> void:
	dir.remove(file)
	dir.remove(file + ".import")
	dir.remove(file + ".uid")


static func slug_from_name(raw: String) -> String:
	var s := nice_name(raw).to_lower().replace(" ", "_")
	if not s.begins_with("prop_"):
		s = "prop_" + s
	return s


static func nice_name(raw: String) -> String:
	var s := raw.replace("Prop_", "").replace("_", " ")
	var out := ""
	for i in s.length():
		var ch := s.substr(i, 1)
		if i > 0 and ch.to_upper() == ch and ch != ch.to_lower() and s.substr(i - 1, 1) != " ":
			out += " "
		out += ch
	return out.strip_edges()


## The name players read for a prop made from mesh [param raw]: [method
## nice_name] without a variant number or Blender copy suffix ("Barrel02",
## "Crate.003" -> "Barrel", "Crate"). The scene file keeps the full slug.
static func display_name_of(raw: String) -> String:
	var s := nice_name(raw)
	var cut := s.length()
	while cut > 0 and (s[cut - 1] in "0123456789. _"):
		cut -= 1
	return s.substr(0, cut) if cut > 0 else s


static func _mesh_size(mi: MeshInstance3D) -> Vector3:
	var aabb := mi.mesh.get_aabb()
	var scale := mi.scale.abs()
	return Vector3(aabb.size.x * scale.x, aabb.size.y * scale.y, aabb.size.z * scale.z)
