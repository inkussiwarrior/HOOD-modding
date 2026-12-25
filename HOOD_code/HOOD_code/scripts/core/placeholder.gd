@tool
class_name Placeholder
extends RefCounted

## Generates stand-in icons and low-poly meshes from an ItemData description.
##
## Nothing here is permanent art. As soon as an ItemData has [member
## ItemData.icon] / [member ItemData.world_scene] filled in, that asset wins and
## these generators are skipped entirely.

const ICON_SIZE := 48
## Longest edge, in metres, that a held placeholder is allowed to reach.
const HAND_MAX_SIZE := 0.13
const PropMesh := preload("res://scripts/props/prop_finish.gd")

static var _icons: Dictionary = {}
static var _meshes: Dictionary = {}


# --------------------------------------------------------------------------
# Icons
# --------------------------------------------------------------------------

static func icon_for(item: ItemData) -> Texture2D:
	if item == null:
		return null
	if item.icon != null:
		return item.icon
	var key := "%d|%s" % [item.icon_shape, item.tint.to_html(false)]
	if _icons.has(key):
		return _icons[key]

	var tex := _draw_icon(item.icon_shape, item.tint)
	_icons[key] = tex
	return tex


static func _draw_icon(shape: ItemData.IconShape, tint: Color) -> ImageTexture:
	var n := ICON_SIZE
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))

	var mask := PackedByteArray()
	mask.resize(n * n)
	for y in n:
		for x in n:
			var u := (float(x) + 0.5) / n * 2.0 - 1.0
			var v := (float(y) + 0.5) / n * 2.0 - 1.0
			mask[y * n + x] = 1 if _inside(shape, u, v) else 0

	var outline := tint.darkened(0.62)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(tint.to_rgba32()) + int(shape) * 7919

	for y in n:
		for x in n:
			if mask[y * n + x] == 0:
				continue
			# A pixel touching empty space becomes the outline.
			var is_edge := false
			for oy in [-1, 0, 1]:
				for ox in [-1, 0, 1]:
					var nx: int = x + ox
					var ny: int = y + oy
					if nx < 0 or ny < 0 or nx >= n or ny >= n or mask[ny * n + nx] == 0:
						is_edge = true
			if is_edge:
				img.set_pixel(x, y, outline)
				continue

			# Cheap directional shading: lit from the upper left.
			var u := (float(x) + 0.5) / n * 2.0 - 1.0
			var v := (float(y) + 0.5) / n * 2.0 - 1.0
			var light: float = 1.12 - (u + v) * 0.18
			light += (rng.randf() - 0.5) * 0.06
			var c := Color(
				clampf(tint.r * light, 0.0, 1.0),
				clampf(tint.g * light, 0.0, 1.0),
				clampf(tint.b * light, 0.0, 1.0),
				1.0)
			img.set_pixel(x, y, c)

	return ImageTexture.create_from_image(img)


static func _inside(shape: ItemData.IconShape, u: float, v: float) -> bool:
	match shape:
		ItemData.IconShape.SQUARE:
			return absf(u) < 0.62 and absf(v) < 0.62
		ItemData.IconShape.CIRCLE:
			return Vector2(u, v).length() < 0.66
		ItemData.IconShape.TRIANGLE:
			if v < -0.66 or v > 0.58:
				return false
			return absf(u) <= 0.68 * (v + 0.66) / 1.24
		ItemData.IconShape.DIAMOND:
			return absf(u) + absf(v) < 0.76
		ItemData.IconShape.BAR:
			return absf(u) < 0.74 and absf(v) < 0.24
		ItemData.IconShape.RING:
			var d := Vector2(u, v).length()
			return d < 0.68 and d > 0.34
		ItemData.IconShape.BOTTLE:
			if v < -0.28:
				return absf(u) < 0.18 and v > -0.76
			return absf(u) < 0.42 and v < 0.72
		ItemData.IconShape.CAN:
			return absf(u) < 0.46 and absf(v) < 0.64
		ItemData.IconShape.SPARK:
			return sqrt(absf(u)) + sqrt(absf(v)) < 1.05
	return false


# --------------------------------------------------------------------------
# Meshes
# --------------------------------------------------------------------------

static func mesh_for(item: ItemData) -> Mesh:
	var key := "%d|%s" % [item.mesh_kind, str(item.mesh_size)]
	if _meshes.has(key):
		return _meshes[key]
	var m := _build_mesh(item.mesh_kind, item.mesh_size)
	_meshes[key] = m
	return m


static func _build_mesh(kind: ItemData.MeshKind, size: Vector3) -> Mesh:
	match kind:
		ItemData.MeshKind.PLATE:
			var b := BoxMesh.new()
			b.size = Vector3(size.x, maxf(size.y * 0.18, 0.02), size.z)
			return b
		ItemData.MeshKind.ROD:
			var c := CylinderMesh.new()
			c.top_radius = size.x * 0.16
			c.bottom_radius = size.x * 0.16
			c.height = size.y
			c.radial_segments = 6
			c.rings = 0
			return c
		ItemData.MeshKind.CYLINDER, ItemData.MeshKind.CAN:
			var c2 := CylinderMesh.new()
			c2.top_radius = size.x * 0.5
			c2.bottom_radius = size.x * 0.5
			c2.height = size.y
			c2.radial_segments = 8
			c2.rings = 0
			return c2
		ItemData.MeshKind.BOTTLE:
			var c3 := CylinderMesh.new()
			c3.top_radius = size.x * 0.18
			c3.bottom_radius = size.x * 0.5
			c3.height = size.y
			c3.radial_segments = 8
			c3.rings = 1
			return c3
		ItemData.MeshKind.WEDGE:
			var p := PrismMesh.new()
			p.size = size
			return p
		ItemData.MeshKind.SPHERE:
			var s := SphereMesh.new()
			s.radius = size.x * 0.5
			s.height = size.y
			s.radial_segments = 8
			s.rings = 4
			return s
		_:
			var box := BoxMesh.new()
			box.size = size
			return box


## Ready-to-parent visual for an item, honouring a custom scene when present.
static func visual_for(item: ItemData) -> Node3D:
	if item == null:
		return null
	if item.world_scene != null:
		var custom := item.world_scene.instantiate() as Node3D
		restore_glass_materials(custom)
		_flatten_apartment(custom, item.world_scene.resource_path)
		share_local_materials(custom)
		return custom
	var mi := MeshInstance3D.new()
	mi.name = "PlaceholderMesh"
	mi.mesh = mesh_for(item)
	mi.material_override = RetroStyle.material(item.tint, RetroStyle.TextureKind.NOISE)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## Visual used when the item is held in the player's hand. Placeholders get a
## slight tilt and a size cap so a big prop does not fill the screen.
static func hand_visual_for(item: ItemData) -> Node3D:
	if item == null:
		return null
	if item.hand_scene != null:
		var custom := item.hand_scene.instantiate() as Node3D
		restore_glass_materials(custom)
		_flatten_apartment(custom, item.hand_scene.resource_path)
		share_local_materials(custom)
		_apply_hand_pose(custom, item)
		return custom

	var inner := visual_for(item)
	if inner == null:
		return null

	var holder := Node3D.new()
	holder.name = "HandVisual"
	holder.add_child(inner)
	holder.rotation_degrees = Vector3(-12.0, 28.0, 9.0)

	var largest := maxf(item.mesh_size.x, maxf(item.mesh_size.y, item.mesh_size.z))
	holder.scale = Vector3.ONE * minf(1.0, HAND_MAX_SIZE / maxf(largest, 0.001))
	_apply_hand_pose(holder, item)
	return holder


## The item's `hand_scene` as it is (no hand pose), for a bone socket on the
## first-person arms ([FpGrips]); null without one.
static func socket_visual_for(item: ItemData) -> Node3D:
	if item == null or item.hand_scene == null:
		return null
	var custom := item.hand_scene.instantiate() as Node3D
	if custom == null:
		return null
	restore_glass_materials(custom)
	_flatten_apartment(custom, item.hand_scene.resource_path)
	share_local_materials(custom)
	return custom


static func _flatten_apartment(root: Node, scene_path: String) -> void:
	if root == null or not scene_path.contains("ApartmentFurniturePSX"):
		return
	PropMesh.flatten(root)


static func _apply_hand_pose(node: Node3D, item: ItemData) -> void:
	if node == null or item == null:
		return
	var s := item.hand_scale
	node.scale *= Vector3(maxf(s.x, 0.01), maxf(s.y, 0.01), maxf(s.z, 0.01))
	node.position += item.hand_offset


## Shared-sheet import stamps the atlas onto untextured glass. Strip that so
## M_HalfGlass (and similar) stay transparent instead of sampling empty UVs.
static func restore_glass_materials(root: Node) -> void:
	if root == null:
		return
	if root is MeshInstance3D:
		_restore_glass_on_mesh(root as MeshInstance3D)
	for child: Node in root.get_children():
		restore_glass_materials(child)


static func _restore_glass_on_mesh(mi: MeshInstance3D) -> void:
	if mi.material_override is Material and _is_glass_material(mi.material_override):
		mi.material_override = _glass_material(mi.material_override)
	if mi.mesh == null:
		return
	for i in mi.mesh.get_surface_count():
		var mat := mi.get_active_material(i)
		if mat == null or not _is_glass_material(mat):
			continue
		mi.set_surface_override_material(i, _glass_material(mat))


static func _is_glass_material(mat: Material) -> bool:
	if mat == null:
		return false
	if String(mat.resource_name).to_lower().contains("glass"):
		return true
	var bm := mat as BaseMaterial3D
	if bm == null:
		return false
	return bm.metallic > 0.3 \
		and bm.roughness <= 0.2 \
		and bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED


## Item models' per-instance materials, one shared copy per mesh surface.
static var _surface_cache: Dictionary = {}


## The shared-sheet import marks its patched materials local to scene (and
## the flatten / glass passes copy theirs), so every instance of an item model
## got its own copy. Freed with the model, such a copy died just before the
## mesh's render instance, which then read it: a headless (dummy renderer)
## engine error per item model freed. One copy per mesh surface is shared by
## every instance instead; nothing edits these in place.
static func share_local_materials(root: Node) -> void:
	if root == null:
		return
	var nodes: Array[Node] = [root]
	nodes.append_array(root.find_children("*", "MeshInstance3D", true, false))
	for node: Node in nodes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in mi.get_surface_override_material_count():
			var mat := mi.get_surface_override_material(s)
			if mat == null or not mat.resource_local_to_scene or not mat.resource_path.is_empty():
				continue
			var key := [mi.mesh, s]
			var shared: Material = _surface_cache.get(key)
			if shared == null:
				_surface_cache[key] = mat
			elif shared != mat:
				mi.set_surface_override_material(s, shared)


## One patched copy per source material, shared by every model that uses it.
## A copy owned by a single mesh died just before that mesh's render instance
## when the node was freed (a quick-slot drink put away), and the renderer
## then read the freed material: an engine error on every such free.
static var _glass_cache: Dictionary = {}


static func _glass_material(mat: Material) -> Material:
	var bm := mat as BaseMaterial3D
	if bm == null:
		return mat
	if bm.albedo_texture == null \
			and bm.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA \
			and bm.cull_mode == BaseMaterial3D.CULL_DISABLED:
		return mat
	var cached: Material = _glass_cache.get(mat)
	if cached != null:
		return cached
	var patched := mat.duplicate()
	_glass_cache[mat] = patched
	patched.resource_local_to_scene = true
	bm = patched as BaseMaterial3D
	bm.albedo_texture = null
	bm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bm.cull_mode = BaseMaterial3D.CULL_DISABLED
	if bm.albedo_color.a >= 0.98:
		bm.albedo_color.a = 0.44
	return patched


## Simple box prop used when a placeable item has no custom scene.
static func placeable_visual_for(item: ItemData) -> Node3D:
	if item.placeable_scene != null:
		return item.placeable_scene.instantiate() as Node3D
	var mi := MeshInstance3D.new()
	mi.name = "PlaceholderMesh"
	var box := BoxMesh.new()
	box.size = item.placement_size
	mi.mesh = box
	mi.position.y = item.placement_size.y * 0.5
	mi.material_override = RetroStyle.material(item.tint, RetroStyle.TextureKind.NOISE)
	return mi


## Visual for a physics drop. Placeable furniture is a plain box so a sofa
## does not spawn as a full prop; clothing and armour lie as their own worn
## model ([method worn_drop_visual]); materials and tools keep their item mesh.
static func drop_visual_for(item: ItemData) -> Node3D:
	if item == null:
		return null
	# Hands-only machines (pots, racks, lamps) are carried as the real thing.
	if item.is_carry_only() and item.is_placeable() and item.placeable_scene != null:
		var model := meshes_of(item.placeable_scene)
		if model != null:
			return model
	# Flat-pack furniture kits: a cardboard box with the item printed on it.
	# Oversized pocket items ([member ItemData.boxed], the heist drill) too.
	if item.is_placeable() or item.boxed:
		return packaged_box(item, kit_box_size(item))
	if item.world_scene == null and item.armor_scene != null:
		var worn := worn_drop_visual(item)
		if worn != null:
			return worn
	return visual_for(item)


const BOX_SCENE := "res://assets/Furniture/ApartmentFurniturePSX/props/box.glb"
## The one box every furniture / machine kit comes in, a sofa or a wall
## switch alike. Sized to one storage socket ([constant StorageVolume.CELL],
## 0.36 m: what G and the storage window fill), so a row of kits on a shelf
## sits side by side, square to the shelf, under the shelf above (a
## shelf_unit level is 0.40 m high and 0.5 m deep).
const KIT_BOX := Vector3(0.34, 0.28, 0.32)
## A loose pocket item whose model is bigger than this (metres) on its
## smallest side cannot lie on a shelf level or in a storage socket in any
## way up: it needs [member ItemData.boxed] (smoke `_test_oversize_box`).
const OVERSIZE := 0.6


## The box a furniture kit comes in: always [constant KIT_BOX], never sized
## from the furniture, so every kit box on a shelf matches.
static func kit_box_size(_item: ItemData) -> Vector3:
	return KIT_BOX


# --------------------------------------------------------------------------
# Dropped clothing and armour
# --------------------------------------------------------------------------

## Soft pieces lying on the floor are this thick, as a share of how deep they
## are worn (a jacket lies flat, not as if someone were still in it).
const WORN_SOFT_SQUASH := 0.45
## Vests with plates keep more of their shape.
const WORN_PLATE_SQUASH := 0.7
## Gap left between a pair of gloves or shoes pulled together.
const WORN_PAIR_GAP := 0.03

## Item id -> the item's worn model baked at rest and laid down ([ArrayMesh]).
static var _worn_meshes: Dictionary = {}


## A dropped wearable: the item's [member ItemData.armor_scene] (skinned to
## the character rig) baked once at its rest pose into one static mesh, laid
## down the way that piece lies on a floor and centred on its origin. Hats,
## glasses and shoes stand as worn; tops, pants, masks and gloves lie face up.
## Null when the scene has no mesh.
static func worn_drop_visual(item: ItemData) -> Node3D:
	var mesh := worn_rest_mesh(item)
	if mesh == null:
		return null
	var mi := MeshInstance3D.new()
	mi.name = "WornModel"
	mi.mesh = mesh
	return mi


## The baked, laid-down mesh behind [method worn_drop_visual] (one per item).
static func worn_rest_mesh(item: ItemData) -> ArrayMesh:
	if item == null or item.armor_scene == null:
		return null
	if _worn_meshes.has(item.id):
		return _worn_meshes[item.id]
	var mesh := _bake_worn(item)
	_worn_meshes[item.id] = mesh
	return mesh


static func _bake_worn(item: ItemData) -> ArrayMesh:
	var model := meshes_of(item.armor_scene)
	if model == null:
		return null
	var slot := item.armor_slot
	var pair := slot == ItemData.ArmorSlot.GLOVES or slot == ItemData.ArmorSlot.BOOTS
	var lay := Basis.IDENTITY
	match slot:
		ItemData.ArmorSlot.BODY, ItemData.ArmorSlot.LEGS, ItemData.ArmorSlot.MASK, \
				ItemData.ArmorSlot.GLOVES, ItemData.ArmorSlot.LEGS_ARMOR:
			# Front (+Z on the rig) up, then flattened.
			lay = Basis.from_scale(Vector3(1.0, WORN_SOFT_SQUASH, 1.0)) * Basis(Vector3.RIGHT, -PI * 0.5)
		ItemData.ArmorSlot.CHEST:
			lay = Basis.from_scale(Vector3(1.0, WORN_PLATE_SQUASH, 1.0)) * Basis(Vector3.RIGHT, -PI * 0.5)
	# Every triangle surface in the rig's space, bones dropped.
	var parts: Array[Dictionary] = []
	for child: Node in model.get_children():
		var mi := child as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var nb := mi.transform.basis.inverse().transposed()
		for s in mi.mesh.get_surface_count():
			if mi.mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var arrays := mi.mesh.surface_get_arrays(s)
			var verts := arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
			if verts.is_empty():
				continue
			for i in verts.size():
				verts[i] = mi.transform * verts[i]
			var normals := PackedVector3Array()
			if arrays[Mesh.ARRAY_NORMAL] != null:
				normals = arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array
			for i in normals.size():
				normals[i] = (nb * normals[i]).normalized()
			# The .glb.import maps each piece onto its shared photo sheet.
			var mat := mi.get_active_material(s)
			parts.append({"arrays": arrays, "verts": verts, "normals": normals, "material": mat})
	model.free()
	if parts.is_empty():
		return null
	# A pair (gloves, shoes) worn a body apart lies side by side.
	if pair:
		var inner_r := INF
		var inner_l := -INF
		for part: Dictionary in parts:
			for v: Vector3 in (part["verts"] as PackedVector3Array):
				if v.x >= 0.0:
					inner_r = minf(inner_r, v.x)
				else:
					inner_l = maxf(inner_l, v.x)
		if inner_r < INF and inner_l > -INF:
			var shift_r := inner_r - WORN_PAIR_GAP * 0.5
			var shift_l := inner_l + WORN_PAIR_GAP * 0.5
			for part: Dictionary in parts:
				var verts: PackedVector3Array = part["verts"]
				for i in verts.size():
					verts[i].x -= shift_r if verts[i].x >= 0.0 else shift_l
				part["verts"] = verts
	var nlay := lay.inverse().transposed()
	var bounds := AABB()
	var first := true
	for part: Dictionary in parts:
		var verts: PackedVector3Array = part["verts"]
		var normals: PackedVector3Array = part["normals"]
		for i in verts.size():
			verts[i] = lay * verts[i]
			bounds = AABB(verts[i], Vector3.ZERO) if first else bounds.expand(verts[i])
			first = false
		for i in normals.size():
			normals[i] = (nlay * normals[i]).normalized()
		part["verts"] = verts
		part["normals"] = normals
	var centre := bounds.get_center()
	var mesh := ArrayMesh.new()
	mesh.resource_name = "%s_dropped" % String(item.id)
	for part: Dictionary in parts:
		var verts: PackedVector3Array = part["verts"]
		for i in verts.size():
			verts[i] -= centre
		var normals: PackedVector3Array = part["normals"]
		var arrays: Array = part["arrays"]
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals if not normals.is_empty() else null
		arrays[Mesh.ARRAY_TANGENT] = null
		arrays[Mesh.ARRAY_BONES] = null
		arrays[Mesh.ARRAY_WEIGHTS] = null
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		if part["material"] != null:
			mesh.surface_set_material(mesh.get_surface_count() - 1, part["material"])
	_finish_worn_surfaces(mesh)
	return mesh


## The same paint a worn piece gets ([method CharacterVisual.finish_worn_materials]:
## an unmapped clothing sheet gets its shared material, untextured armour the
## Sheet_Armor atlas), baked into [param mesh]'s own surfaces. Loaded by path:
## this @tool script stays free of the character scripts at compile time.
static func _finish_worn_surfaces(mesh: ArrayMesh) -> void:
	var visual := load("res://scripts/characters/character_visual.gd") as GDScript
	if visual == null:
		return
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	visual.call(&"finish_worn_materials", mi, Color.WHITE)
	for s in mesh.get_surface_count():
		var mat := mi.get_surface_override_material(s)
		if mat != null:
			mesh.surface_set_material(s, mat)
	mi.free()


## A cardboard box ([constant BOX_SCENE]) stretched to [param size], centred on
## its origin, with [param item]'s icon on the front, back and top. Shop
## shelves and Stock.gom boxes use it too.
static func packaged_box(item: ItemData, size: Vector3) -> Node3D:
	var holder := Node3D.new()
	holder.name = "PackagedBox"
	var packed := load(BOX_SCENE) as PackedScene if ResourceLoader.exists(BOX_SCENE) else null
	var model := meshes_of(packed)
	if model != null:
		var bounds := mesh_bounds(model)
		var scale := Vector3.ONE
		if bounds.size.x > 0.001 and bounds.size.y > 0.001 and bounds.size.z > 0.001:
			scale = size / bounds.size
		model.scale = scale
		model.position = -bounds.get_center() * scale
		holder.add_child(model)
	else:
		var mi := MeshInstance3D.new()
		var cube := BoxMesh.new()
		cube.size = size
		mi.mesh = cube
		mi.material_override = RetroStyle.material(Color(0.64, 0.47, 0.29), RetroStyle.TextureKind.NOISE)
		holder.add_child(mi)
	var icon := icon_for(item)
	if icon != null:
		var tall := float(icon.get_height())
		var side := minf(size.x, size.y) * 0.7 / maxf(tall, 1.0)
		var top := minf(size.x, size.z) * 0.7 / maxf(tall, 1.0)
		_add_print(holder, icon, side, Vector3(0.0, 0.0, size.z * 0.5 + 0.003), Vector3.ZERO)
		_add_print(holder, icon, side, Vector3(0.0, 0.0, -size.z * 0.5 - 0.003), Vector3(0.0, PI, 0.0))
		_add_print(holder, icon, top, Vector3(0.0, size.y * 0.5 + 0.003, 0.0), Vector3(-PI * 0.5, 0.0, 0.0))
	return holder


static func _add_print(holder: Node3D, icon: Texture2D, pixel: float, at: Vector3, rot: Vector3) -> void:
	var sprite := Sprite3D.new()
	sprite.name = "Print"
	sprite.texture = icon
	sprite.pixel_size = pixel
	sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	sprite.shaded = true
	sprite.double_sided = false
	sprite.position = at
	sprite.rotation = rot
	holder.add_child(sprite)


## Box around every mesh under [param root], in [param root]'s own space.
static func mesh_bounds(root: Node3D) -> AABB:
	var out := AABB()
	var found := false
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		var xf := Transform3D.IDENTITY
		var at: Node = mi
		while at != null and at != root:
			if at is Node3D:
				xf = (at as Node3D).transform * xf
			at = at.get_parent()
		var box := xf * mi.mesh.get_aabb()
		out = box if not found else out.merge(box)
		found = true
	return out


## Only the meshes of [param scene], posed as authored. The scene is never added
## to the tree, so prop scripts (groups, saves, power) do not wake up. Null when
## the scene builds its look at runtime.
static func meshes_of(scene: PackedScene) -> Node3D:
	if scene == null:
		return null
	var root := scene.instantiate() as Node3D
	if root == null:
		return null
	var holder := Node3D.new()
	holder.name = "Model"
	var nodes: Array[Node] = [root]
	nodes.append_array(root.find_children("*", "MeshInstance3D", true, false))
	for node: Node in nodes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.visible:
			continue
		var xf := Transform3D.IDENTITY
		var at: Node = mi
		while at != null and at != root:
			if at is Node3D:
				xf = (at as Node3D).transform * xf
			at = at.get_parent()
		var copy := MeshInstance3D.new()
		copy.mesh = mi.mesh
		copy.skin = null
		copy.material_override = mi.material_override
		for s in mi.get_surface_override_material_count():
			copy.set_surface_override_material(s, mi.get_surface_override_material(s))
		copy.transform = xf
		holder.add_child(copy)
	root.free()
	if holder.get_child_count() == 0:
		holder.free()
		return null
	restore_glass_materials(holder)
	_flatten_apartment(holder, scene.resource_path)
	share_local_materials(holder)
	return holder


static func drop_box_size(item: ItemData) -> Vector3:
	if item == null:
		return Vector3(0.16, 0.16, 0.16)
	if item.boxed:
		return KIT_BOX
	if item.is_placeable():
		return item.placement_size.max(Vector3(0.2, 0.12, 0.2))
	return item.mesh_size.max(Vector3(0.08, 0.08, 0.08))


static func clear_cache() -> void:
	_icons.clear()
	_meshes.clear()
	_worn_meshes.clear()
