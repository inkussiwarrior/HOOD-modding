class_name Whiteboard
extends StaticBody3D

## Placeable office board. Surface 0 (frame) stays as imported. Surface 1 is
## a unique ink overlay so every board can be drawn on, and strokes replicate.

const DRAW_SURFACE := 1
const TEX := 384
const INK_SHADER := preload("res://shaders/whiteboard_surface.gdshader")
const MAX_STROKE_POINTS := 16
const STROKE_SEND_SEC := 0.05
const BRUSH_UV := 0.011

@export var model_scene: PackedScene
@export var item_id: StringName = &"whiteboard"
@export var furniture_name: String = "Whiteboard"
@export var marker_color: Color = Color(0.0, 0.0, 0.0, 1.0)

var _interact: Interactable
var _board_mesh: MeshInstance3D
var _tris: Array[Dictionary] = []
var _ink: Image
var _ink_tex: ImageTexture
var _has_ink := false
var _drawer: Player
var _pending: PackedVector2Array = PackedVector2Array()
var _last_uv := Vector2(-1, -1)
var _send_left := 0.0
var _drawing := false


func _ready() -> void:
	add_to_group(&"placed_prop")
	set_meta(&"prop_item_id", item_id)
	collision_layer = 16
	collision_mask = 0
	_mount_model()
	_normalize_model_scale()
	var aabb := _model_aabb()
	_ensure_collision(aabb)
	_bind_draw_surface()
	_add_interactable(aabb)
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))
	if not NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		_rpc_request_sync.rpc_id(NetUtil.SERVER_ID)
	set_physics_process(true)
	tree_exiting.connect(_kick_drawer)


func has_ink() -> bool:
	return _has_ink


func paint_for_test(from_uv: Vector2, to_uv: Vector2, erase: bool = false) -> void:
	var pts := PackedVector2Array()
	pts.append(from_uv)
	pts.append(to_uv)
	_apply_stroke(pts, marker_color, BRUSH_UV, erase)


func _physics_process(delta: float) -> void:
	if _drawer == null:
		# Nobody at the board: no tick until [method _start_draw].
		set_physics_process(false)
		return
	if not is_instance_valid(_drawer) or _drawer.is_dead() or not _drawer.is_drawing_board():
		_stop_draw()
		return
	if _drawer.global_position.distance_to(global_position) > 3.4:
		_stop_draw()
		return
	if not UIManager.gameplay_has_focus():
		_flush_stroke()
		_drawing = false
		return
	if Input.is_action_just_pressed(&"alt_use_item"):
		_flush_stroke()
		_clear_board()
		_drawing = false
		_last_uv = Vector2(-1, -1)
		return
	var want_draw := Input.is_action_pressed(&"use_item")
	if want_draw:
		_drawing = true
		_sample_look()
	else:
		_flush_stroke()
		_drawing = false
		_last_uv = Vector2(-1, -1)
	if _pending.size() > 0:
		_send_left -= delta
		if _send_left <= 0.0 or _pending.size() >= MAX_STROKE_POINTS:
			_flush_stroke()


func _sample_look() -> void:
	var uv := _pick_uv(_drawer.aim_origin(), _drawer.aim_direction())
	if uv.x < 0.0:
		_last_uv = Vector2(-1, -1)
		return
	if _pending.is_empty():
		_send_left = STROKE_SEND_SEC
		if _last_uv.x >= 0.0:
			_pending.append(_last_uv)
		_pending.append(uv)
	else:
		_pending.append(uv)
	if _last_uv.x >= 0.0:
		var pair := PackedVector2Array()
		pair.append(_last_uv)
		pair.append(uv)
		_apply_stroke(pair, marker_color, BRUSH_UV, false)
	_last_uv = uv


func _flush_stroke() -> void:
	if _pending.is_empty():
		return
	if _pending.size() == 1:
		_pending.append(_pending[0])
	var pts := _pending
	_pending = PackedVector2Array()
	_submit_stroke(pts, marker_color, BRUSH_UV, false)


func _submit_stroke(points: PackedVector2Array, color: Color, radius: float, erase: bool) -> void:
	if NetUtil.is_server(self):
		_broadcast_stroke(points, color, radius, erase, 0)
	else:
		_rpc_submit_stroke.rpc_id(NetUtil.SERVER_ID, points, color, radius, erase)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_submit_stroke(points: PackedVector2Array, color: Color, radius: float, erase: bool) -> void:
	if not NetUtil.is_server(self):
		return
	var sender := multiplayer.get_remote_sender_id()
	if not _sender_in_reach(sender):
		return
	# A client's stroke is stamped pixel by pixel between its points: one far
	# or non-finite point was billions of stamps (the host hung) and went on
	# to every peer. Honest strokes hold at most MAX_STROKE_POINTS on the board.
	if points.size() > MAX_STROKE_POINTS * 2 or not is_finite(radius):
		return
	for i: int in points.size():
		if not points[i].is_finite():
			return
		points[i] = points[i].clamp(Vector2(-0.1, -0.1), Vector2(1.1, 1.1))
	_apply_stroke(points, color, radius, erase)
	_broadcast_stroke(points, color, radius, erase, sender)


func _broadcast_stroke(points: PackedVector2Array, color: Color, radius: float, erase: bool, skip_peer: int) -> void:
	if multiplayer.multiplayer_peer == null:
		return
	for peer: int in multiplayer.get_peers():
		if peer == skip_peer:
			continue
		_rpc_play_stroke.rpc_id(peer, points, color, radius, erase)


func _clear_board() -> void:
	_apply_clear()
	if NetUtil.is_server(self):
		_broadcast_clear(0)
	else:
		_rpc_submit_clear.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_submit_clear() -> void:
	if not NetUtil.is_server(self):
		return
	var sender := multiplayer.get_remote_sender_id()
	if not _sender_in_reach(sender):
		return
	_apply_clear()
	_broadcast_clear(sender)


func _broadcast_clear(skip_peer: int) -> void:
	if multiplayer.multiplayer_peer == null:
		return
	for peer: int in multiplayer.get_peers():
		if peer == skip_peer:
			continue
		_rpc_play_clear.rpc_id(peer)


@rpc("authority", "call_remote", "reliable")
func _rpc_play_clear() -> void:
	if not NetUtil.from_server(self) and multiplayer.multiplayer_peer != null:
		return
	_apply_clear()


func _apply_clear() -> void:
	_ensure_ink()
	_ink.fill(Color(0, 0, 0, 0))
	_has_ink = false
	if _ink_tex != null:
		_ink_tex.update(_ink)
	_pending = PackedVector2Array()
	_last_uv = Vector2(-1, -1)


@rpc("authority", "call_remote", "reliable")
func _rpc_play_stroke(points: PackedVector2Array, color: Color, radius: float, erase: bool) -> void:
	if not NetUtil.from_server(self) and multiplayer.multiplayer_peer != null:
		return
	_apply_stroke(points, color, radius, erase)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_sync() -> void:
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer <= 0:
		return
	_rpc_apply_ink.rpc_id(peer, _ink_png())


## Blank boards send an empty array, which Godot delivers as no argument at
## all: without the default every late joiner logged one engine error per board.
@rpc("authority", "call_remote", "reliable")
func _rpc_apply_ink(png: PackedByteArray = PackedByteArray()) -> void:
	if not NetUtil.from_server(self) and multiplayer.multiplayer_peer != null:
		return
	_load_png(png)


func to_save_state() -> Dictionary:
	if not _has_ink:
		return {}
	return {"png": Marshalls.raw_to_base64(_ink_png())}


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	var raw := String((data as Dictionary).get("png", ""))
	if raw.is_empty():
		return
	_load_png(Marshalls.base64_to_raw(raw))


func activate_local(player: Node) -> void:
	var p := player as Player
	if p == null or not p.is_local:
		return
	_start_draw(p)


func _start_draw(player: Player) -> void:
	if _drawer == player:
		return
	if _drawer != null and is_instance_valid(_drawer) and _drawer != player:
		_drawer.end_draw_board()
	_drawer = player
	set_physics_process(true)
	player.begin_draw_board(self)


func _kick_drawer() -> void:
	if _drawer != null and is_instance_valid(_drawer):
		_drawer.end_draw_board()
	_drawer = null


func stop_drawer(player: Player) -> void:
	if _drawer != player:
		return
	_flush_stroke()
	_drawer = null
	_drawing = false
	_last_uv = Vector2(-1, -1)


func _stop_draw() -> void:
	if _drawer != null and is_instance_valid(_drawer):
		_drawer.end_draw_board()
	else:
		stop_drawer(_drawer)


func _prompt(_player: Node) -> String:
	return "Draw on %s" % furniture_name


func _mount_model() -> void:
	if has_node(^"Model"):
		return
	if model_scene == null:
		return
	var model := model_scene.instantiate() as Node3D
	if model == null:
		return
	model.name = "Model"
	add_child(model)


func _normalize_model_scale() -> void:
	var model := get_node_or_null(^"Model") as Node3D
	if model == null:
		return
	var aabb := _local_aabb(model)
	if aabb.size.length() > 20.0:
		model.scale *= 0.01


func _bind_draw_surface() -> void:
	_board_mesh = _find_board_mesh()
	_ensure_ink()
	if _board_mesh == null or _board_mesh.mesh == null:
		return
	if _board_mesh.mesh.get_surface_count() <= DRAW_SURFACE:
		return
	var mat := ShaderMaterial.new()
	mat.shader = INK_SHADER
	mat.set_shader_parameter(&"ink_texture", _ink_tex)
	mat.set_shader_parameter(&"ink_color", marker_color)
	_board_mesh.set_surface_override_material(DRAW_SURFACE, mat)
	_cache_tris()


func _find_board_mesh() -> MeshInstance3D:
	var model := get_node_or_null(^"Model")
	if model is MeshInstance3D and (model as MeshInstance3D).mesh != null \
			and (model as MeshInstance3D).mesh.get_surface_count() > DRAW_SURFACE:
		return model as MeshInstance3D
	if model != null:
		for node: Node in model.find_children("*", "MeshInstance3D", true, false):
			var mi := node as MeshInstance3D
			if mi != null and mi.mesh != null and mi.mesh.get_surface_count() > DRAW_SURFACE:
				return mi
	return null


func _ensure_ink() -> void:
	if _ink != null:
		return
	_ink = Image.create(TEX, TEX, false, Image.FORMAT_RGBA8)
	_ink.fill(Color(0, 0, 0, 0))
	_ink_tex = ImageTexture.create_from_image(_ink)


func _cache_tris() -> void:
	_tris.clear()
	if _board_mesh == null or _board_mesh.mesh == null:
		return
	var arrays := _board_mesh.mesh.surface_get_arrays(DRAW_SURFACE)
	if arrays.is_empty():
		return
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if indices.is_empty():
		for i in range(0, verts.size() - 2, 3):
			_tris.append(_tri(verts, uvs, i, i + 1, i + 2))
		return
	for i in range(0, indices.size() - 2, 3):
		_tris.append(_tri(verts, uvs, indices[i], indices[i + 1], indices[i + 2]))


func _tri(verts: PackedVector3Array, uvs: PackedVector2Array, a: int, b: int, c: int) -> Dictionary:
	return {
		"a": verts[a], "b": verts[b], "c": verts[c],
		"uva": uvs[a] if a < uvs.size() else Vector2.ZERO,
		"uvb": uvs[b] if b < uvs.size() else Vector2.ZERO,
		"uvc": uvs[c] if c < uvs.size() else Vector2.ZERO,
	}


func _pick_uv(from: Vector3, dir: Vector3) -> Vector2:
	if _board_mesh == null or _tris.is_empty():
		return Vector2(-1, -1)
	var xf := _board_mesh.global_transform
	var inv := xf.affine_inverse()
	var local_from := inv * from
	var local_dir := inv.basis * dir
	var best_d := 1.0e9
	var best := Vector2(-1, -1)
	for tri: Dictionary in _tris:
		var hit: Variant = Geometry3D.ray_intersects_triangle(
			local_from, local_dir, tri["a"], tri["b"], tri["c"])
		if hit == null:
			continue
		var p := hit as Vector3
		var d := local_from.distance_to(p)
		if d >= best_d:
			continue
		best_d = d
		best = _bary_uv(p, tri)
	if best.x < -0.02 or best.x > 1.02 or best.y < -0.02 or best.y > 1.02:
		return Vector2(-1, -1)
	return Vector2(clampf(best.x, 0.0, 1.0), clampf(best.y, 0.0, 1.0))


func _bary_uv(p: Vector3, tri: Dictionary) -> Vector2:
	var a: Vector3 = tri["a"]
	var b: Vector3 = tri["b"]
	var c: Vector3 = tri["c"]
	var v0 := b - a
	var v1 := c - a
	var v2 := p - a
	var d00 := v0.dot(v0)
	var d01 := v0.dot(v1)
	var d11 := v1.dot(v1)
	var d20 := v2.dot(v0)
	var d21 := v2.dot(v1)
	var denom := d00 * d11 - d01 * d01
	if absf(denom) < 0.0000001:
		return Vector2(-1, -1)
	var v := (d11 * d20 - d01 * d21) / denom
	var w := (d00 * d21 - d01 * d20) / denom
	var u := 1.0 - v - w
	return (tri["uva"] as Vector2) * u + (tri["uvb"] as Vector2) * v + (tri["uvc"] as Vector2) * w


func _apply_stroke(points: PackedVector2Array, color: Color, radius: float, erase: bool) -> void:
	if points.size() < 1 or _ink == null:
		return
	var rad := clampf(radius, 0.004, 0.04)
	if points.size() == 1:
		_stamp_dot(points[0] * float(TEX), color, rad * float(TEX), erase)
	else:
		for i in range(1, points.size()):
			_stamp_segment(points[i - 1] * float(TEX), points[i] * float(TEX),
				color, rad * float(TEX), erase)
	_ink_tex.update(_ink)
	if not erase:
		_has_ink = true


func _stamp_segment(a: Vector2, b: Vector2, color: Color, radius: float, erase: bool) -> void:
	var dist := a.distance_to(b)
	var steps := maxi(1, int(ceili(dist)))
	for i in steps + 1:
		var t := float(i) / float(steps)
		_stamp_dot(a.lerp(b, t), color, radius, erase)


func _stamp_dot(center: Vector2, color: Color, radius: float, erase: bool) -> void:
	var r := maxf(radius, 0.6)
	var r2 := r * r
	var x0 := maxi(0, int(floor(center.x - r)))
	var y0 := maxi(0, int(floor(center.y - r)))
	var x1 := mini(TEX - 1, int(ceil(center.x + r)))
	var y1 := mini(TEX - 1, int(ceil(center.y + r)))
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var dx := float(x) + 0.5 - center.x
			var dy := float(y) + 0.5 - center.y
			if dx * dx + dy * dy > r2:
				continue
			if erase:
				_ink.set_pixel(x, y, Color(0, 0, 0, 0))
			else:
				_ink.set_pixel(x, y, color)


func _ink_png() -> PackedByteArray:
	if _ink == null or not _has_ink:
		return PackedByteArray()
	return _ink.save_png_to_buffer()


func _load_png(png: PackedByteArray) -> void:
	_ensure_ink()
	if png.is_empty():
		_ink.fill(Color(0, 0, 0, 0))
		_has_ink = false
		_ink_tex.update(_ink)
		return
	var loaded := Image.new()
	if loaded.load_png_from_buffer(png) != OK:
		return
	loaded.convert(Image.FORMAT_RGBA8)
	if loaded.get_width() != TEX or loaded.get_height() != TEX:
		loaded.resize(TEX, TEX, Image.INTERPOLATE_NEAREST)
	_ink.copy_from(loaded)
	_has_ink = true
	_ink_tex.update(_ink)


func _sender_in_reach(peer: int) -> bool:
	var p := NetUtil.player_for_peer(peer)
	return p != null and p.global_position.distance_to(global_position) <= 4.0


func _model_aabb() -> AABB:
	var model := get_node_or_null(^"Model") as Node3D
	if model == null:
		return AABB(Vector3(-1.08, 0.0, -0.44), Vector3(2.16, 2.56, 0.88))
	return _local_aabb(model)


func _local_aabb(root: Node3D) -> AABB:
	var aabb := AABB()
	var started := false
	var nodes: Array[Node] = []
	if root is MeshInstance3D:
		nodes.append(root)
	nodes.append_array(root.find_children("*", "MeshInstance3D", true, false))
	for node: Node in nodes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var piece := _xform_to(mi, self) * mi.mesh.get_aabb()
		if not started:
			aabb = piece
			started = true
		else:
			aabb = aabb.merge(piece)
	if not started:
		return AABB(Vector3(-1.08, 0.0, -0.44), Vector3(2.16, 2.56, 0.88))
	return aabb


func _xform_to(node: Node3D, ancestor: Node) -> Transform3D:
	var xform := node.transform
	var current: Node = node.get_parent()
	while current != null and current != ancestor:
		if current is Node3D:
			xform = (current as Node3D).transform * xform
		current = current.get_parent()
	return xform


func _ensure_collision(aabb: AABB) -> void:
	if has_node(^"Shape"):
		return
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var box := BoxShape3D.new()
	box.size = aabb.size.max(Vector3(0.4, 0.8, 0.12))
	col.shape = box
	col.position = aabb.get_center()
	add_child(col)


func _add_interactable(aabb: AABB) -> void:
	_interact = Interactable.new()
	_interact.name = "Interactable"
	_interact.display_name = furniture_name
	_interact.verb = "Draw on"
	_interact.max_distance = 3.0
	_interact.visual_root_path = ^".."
	_interact.punch_on_interact = false
	_interact.prompt_provider = _prompt
	add_child(_interact)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = aabb.size + Vector3(0.18, 0.12, 0.18)
	col.shape = box
	col.position = aabb.get_center()
	_interact.add_child(col)
	_interact.refresh_visuals()
