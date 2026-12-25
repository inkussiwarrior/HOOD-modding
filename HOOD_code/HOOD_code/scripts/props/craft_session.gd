extends Node3D

## Local tabletop for the starter bench: spawn sleeping parts, LMB-drag them,
## click the pad when the hopper is full, play the smelt clip.

const PIECE_SCRIPT := preload("res://scripts/props/craft_piece.gd")
const SPAWN_SCRIPT := preload("res://scripts/props/craft_spawn_point.gd")

## Work area half extents in table space (the held part is clamped to it).
const HALF_X := 1.05
const HALF_Z := 0.5
## Invisible fence round the work area while parts are out: walls just past
## the clamp and a lid [constant FENCE_HEIGHT] over the top, on
## [constant CraftPiece.FENCE_LAYER] only, so only the parts hit it (the
## cursor ray, players, cameras and other props pass through).
const FENCE_GAP_X := 0.07
const FENCE_GAP_Z := 0.05
const FENCE_HEIGHT := 0.75
const FENCE_THICK := 0.4

## Batches (one recipe crafted [member _count] times, 0.14.21). A batch of one
## keeps the scene's spawn markers; a bigger one packs every part in rows on
## the left of the bench (table space), clear of the plate's pull radius
## ([method _nearby_counts]: 0.6 m round the Hopper), and lays the results out
## side by side round the output marker, right of the pad.
const BATCH_PARTS_X := Vector2(-0.98, -0.32)
const BATCH_OUT_X := Vector2(0.17, 0.98)
const BATCH_Z := Vector2(-0.44, 0.44)
const BATCH_GAP := 0.02
## The most one batch can be, whatever fits.
const MAX_BATCH := 10

var table: Node3D

var _pieces: Array[RigidBody3D] = []
var _held: RigidBody3D
## The first finished item; [member _outputs] holds every one of a batch.
var _output: RigidBody3D
var _outputs: Array[RigidBody3D] = []
## How many times the laid-out recipe is being made.
var _count := 1
## recipe id -> how many of it fit on the bench at once ([method fit_count]).
var _fits: Dictionary = {}
var _smelting := false
var _taking := false
var _smoke: GPUParticles3D
var _half_done := false
var _fence: StaticBody3D
## Controller ([method pad_grab]): the held part follows this table point
## instead of the cursor. INF: the cursor.
var _pad_aim := Vector3.INF


func setup(host: Node) -> void:
	table = host as Node3D
	name = "CraftSession"
	_ensure_smoke()


func clear() -> void:
	_held = null
	_pad_aim = Vector3.INF
	_output = null
	_outputs.clear()
	_count = 1
	_smelting = false
	_taking = false
	_half_done = false
	for piece: RigidBody3D in _pieces:
		if is_instance_valid(piece):
			piece.queue_free()
	_pieces.clear()
	_set_smoke(false)
	_rewind_anim()
	_drop_fence()


## Lays out [param count] sets of [param recipe]'s parts. One set uses the
## scene's spawn markers; a batch is packed in rows ([method batch_part_spots]).
func spawn_layout(recipe: RecipeData, count: int = 1) -> void:
	clear()
	if table == null or recipe == null:
		return
	_count = maxi(count, 1)
	_ensure_fence()
	if _count > 1:
		var spots := batch_part_spots(recipe, _count)
		if not spots.is_empty():
			for row: Dictionary in spots:
				_spawn_piece(row["id"], table.to_global(row["at"]), false)
			set_process(true)
			return
	var used: Dictionary = {}
	var inputs := recipe.get_all_inputs()
	for id: Variant in inputs:
		var key := StringName(id)
		var need := int(inputs[id]) * _count
		var spots := _spots_for(key)
		for i in need:
			var pos: Vector3
			if i < spots.size():
				used[spots[i]] = true
				pos = spots[i].global_position
			else:
				pos = _fallback_pos(key, i)
			_spawn_piece(key, pos, false)
	set_process(true)


## The finished items: one on the output marker, a batch side by side round
## it ([method batch_output_spots]); never stacked on each other.
func spawn_output(recipe: RecipeData, count: int = 1) -> RigidBody3D:
	if table == null or recipe == null:
		return null
	var spot := _output_spot()
	var pos := table.global_position + Vector3(0.0, 1.05, 0.0)
	if spot != null:
		pos = spot.global_position
	_ensure_fence()
	var spots: Array[Vector3] = []
	if count > 1:
		spots = batch_output_spots(recipe, count)
	if spots.is_empty():
		spots = [table.to_local(pos)]
	_output = null
	_outputs.clear()
	for at: Vector3 in spots:
		var piece := _spawn_piece(recipe.output_id, table.to_global(at), true)
		if _output == null:
			_output = piece
		_outputs.append(piece)
	return _output


## Every finished item still on the bench.
func output_parts() -> Array[RigidBody3D]:
	var out: Array[RigidBody3D] = []
	for piece: RigidBody3D in _outputs:
		if is_instance_valid(piece) and not piece.is_queued_for_deletion():
			out.append(piece)
	return out


# --------------------------------------------------------------------------
# Batches
# --------------------------------------------------------------------------

## How many of [param recipe] one batch can make on this bench: every part
## packed on the left and every result laid out on the right, up to
## [constant MAX_BATCH]. Depends on item sizes only (the same on every peer).
func fit_count(recipe: RecipeData) -> int:
	if recipe == null or table == null:
		return 1
	if _fits.has(recipe.id):
		return int(_fits[recipe.id])
	var n := 1
	while n < MAX_BATCH and not batch_part_spots(recipe, n + 1).is_empty() \
			and not batch_output_spots(recipe, n + 1).is_empty():
		n += 1
	_fits[recipe.id] = n
	return n


## Table-space spots for [param count] sets of the parts, packed in rows
## (biggest first, one id after another) across [constant BATCH_PARTS_X] from
## the back, the block centred front to back: [{id, at}], or [] when they do
## not all fit.
func batch_part_spots(recipe: RecipeData, count: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if recipe == null or table == null:
		return out
	var inputs := recipe.get_all_inputs()
	var ids: Array[StringName] = []
	for id: Variant in inputs:
		ids.append(StringName(id))
	var boxes: Dictionary = {}
	for id: StringName in ids:
		boxes[id] = CraftPiece.box_for(id)
	ids.sort_custom(func(a: StringName, b: StringName) -> bool:
		var da: float = (boxes[a] as Vector3).z
		var db: float = (boxes[b] as Vector3).z
		return da > db if not is_equal_approx(da, db) else String(a) < String(b))
	var sizes: Array[Vector2] = []
	var order: Array[StringName] = []
	for id: StringName in ids:
		var box: Vector3 = boxes[id]
		for i in int(inputs[id]) * count:
			sizes.append(Vector2(box.x, box.z))
			order.append(id)
	var packed := _pack_rows(sizes, BATCH_PARTS_X, BATCH_Z)
	if packed.size() != sizes.size():
		return out
	var surface := float(table.get("surface_y"))
	for i in packed.size():
		var box: Vector3 = boxes[order[i]]
		out.append({"id": order[i],
			"at": Vector3(packed[i].x, surface + box.y * 0.5 + 0.02, packed[i].y)})
	return out


## Table-space spots for [param count] results side by side: rows across the
## bench, centred on the output marker as far as [constant BATCH_OUT_X] /
## [constant BATCH_Z] allow; [] when they do not fit.
func batch_output_spots(recipe: RecipeData, count: int) -> Array[Vector3]:
	var out: Array[Vector3] = []
	if recipe == null or table == null or count < 1:
		return out
	var box := CraftPiece.box_for(recipe.output_id)
	var cell := Vector2(box.x + BATCH_GAP * 2.0, box.z + BATCH_GAP * 2.0)
	var cols_max := int(floor((BATCH_OUT_X.y - BATCH_OUT_X.x) / cell.x))
	var rows_max := int(floor((BATCH_Z.y - BATCH_Z.x) / cell.y))
	if cols_max < 1 or rows_max < 1:
		return out
	# One row across the bench (the bench shot looks at it from the front, so
	# upright results never hide each other), more rows only when it is full,
	# each row as even as it gets.
	var rows := int(ceil(float(count) / cols_max))
	if rows > rows_max:
		return out
	var cols := int(ceil(float(count) / rows))
	var marker := Vector3(0.28, 0.98, 0.0)
	var spot := _output_spot()
	if spot != null:
		marker = table.to_local(spot.global_position)
	var half := Vector2(cols * cell.x, rows * cell.y) * 0.5
	var cx := clampf(marker.x, BATCH_OUT_X.x + half.x, BATCH_OUT_X.y - half.x)
	var cz := clampf(marker.z, BATCH_Z.x + half.y, BATCH_Z.y - half.y)
	var y := float(table.get("surface_y")) + box.y * 0.5 + 0.01
	for i in count:
		var c := i % cols
		var r := i / cols
		out.append(Vector3(cx - half.x + cell.x * (c + 0.5), y, cz - half.y + cell.y * (r + 0.5)))
	return out


## Shelf packing: [param sizes] (x, z footprints) left to right in rows from
## the back of the area, each row as deep as its deepest piece; the block is
## centred front to back. Fewer spots than sizes: they do not all fit.
static func _pack_rows(sizes: Array[Vector2], x_range: Vector2, z_range: Vector2) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var x := x_range.x
	var z := z_range.x
	var depth := 0.0
	for s: Vector2 in sizes:
		if x + s.x > x_range.y + 0.0001 and x > x_range.x:
			z += depth + BATCH_GAP
			x = x_range.x
			depth = 0.0
		if x + s.x > x_range.y + 0.0001 or z + s.y > z_range.y + 0.0001:
			return out
		out.append(Vector2(x + s.x * 0.5, z + s.y * 0.5))
		x += s.x + BATCH_GAP
		depth = maxf(depth, s.y)
	var spare := (z_range.y - (z + depth)) * 0.5
	for i in out.size():
		out[i].y += spare
	return out


func _ensure_fence() -> void:
	if table == null or (_fence != null and is_instance_valid(_fence)):
		return
	_fence = StaticBody3D.new()
	_fence.name = "CraftFence"
	_fence.collision_layer = PIECE_SCRIPT.FENCE_LAYER
	_fence.collision_mask = 0
	var surface := float(table.get("surface_y"))
	var ix := HALF_X + FENCE_GAP_X
	var iz := HALF_Z + FENCE_GAP_Z
	var t := FENCE_THICK
	var h := FENCE_HEIGHT + 0.1
	var mid_y := surface - 0.1 + h * 0.5
	for side: float in [-1.0, 1.0]:
		_fence_box(Vector3(t, h, 2.0 * (iz + t)), Vector3(side * (ix + t * 0.5), mid_y, 0.0))
		_fence_box(Vector3(2.0 * ix, h, t), Vector3(0.0, mid_y, side * (iz + t * 0.5)))
	_fence_box(Vector3(2.0 * (ix + t), t, 2.0 * (iz + t)), Vector3(0.0, surface + FENCE_HEIGHT + t * 0.5, 0.0))
	table.add_child(_fence)


func _fence_box(size: Vector3, at: Vector3) -> void:
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position = at
	_fence.add_child(shape)


func _drop_fence() -> void:
	if _fence != null and is_instance_valid(_fence):
		# A new layout builds its fence the same frame: free the name now.
		_fence.name = "CraftFenceGone"
		_fence.queue_free()
	_fence = null


## True while the invisible fence stands round the work area.
func has_fence() -> bool:
	return _fence != null and is_instance_valid(_fence)


func handle_input(event: InputEvent) -> bool:
	if table == null:
		return false
	if _smelting or _taking:
		return event is InputEventMouseButton
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return false
		if mb.pressed:
			return _on_press()
		if _held != null:
			_on_release()
			return true
		return false
	return false


## Every part of [param count] sets (0: the laid-out batch) is on the plate.
func hopper_ready(recipe: RecipeData, count: int = 0) -> bool:
	if recipe == null:
		return false
	var times := count if count > 0 else _count
	if _counts_meet(hopper_counts(), recipe, times):
		return true
	return _counts_meet(_nearby_counts(), recipe, times)


func _counts_meet(have: Dictionary, recipe: RecipeData, times: int = 1) -> bool:
	var need := recipe.get_all_inputs()
	for id: Variant in need:
		if int(have.get(StringName(id), 0)) < int(need[id]) * times:
			return false
	return not need.is_empty()


## Parts the plate counts, by id: a batch piles up past the Hopper's top, so
## it also takes the parts round the plate, as [method hopper_ready] does.
func plate_counts() -> Dictionary:
	var out := hopper_counts()
	if _count <= 1:
		return out
	var near := _nearby_counts()
	for id: Variant in near:
		out[id] = maxi(int(out.get(id, 0)), int(near[id]))
	return out


func _nearby_counts() -> Dictionary:
	var out: Dictionary = {}
	var hopper := _hopper()
	var origin := hopper.global_position if hopper != null else table.global_position
	for piece: RigidBody3D in _pieces:
		if not is_instance_valid(piece) or bool(piece.get("is_output")):
			continue
		if piece.global_position.distance_to(origin) > 0.6:
			continue
		var key := StringName(str(piece.get("item_id")))
		out[key] = int(out.get(key, 0)) + 1
	return out


func hopper_counts() -> Dictionary:
	var out: Dictionary = {}
	var hopper := _hopper()
	if hopper == null:
		return out
	for body: Node in hopper.get_overlapping_bodies():
		var piece := body as RigidBody3D
		if piece == null or not _is_piece(piece) or bool(piece.get("is_output")) \
				or piece == _held or bool(piece.get("flying")):
			continue
		var key := StringName(str(piece.get("item_id")))
		out[key] = int(out.get(key, 0)) + 1
	return out


func piece_count() -> int:
	var n := 0
	for piece: RigidBody3D in _pieces:
		if is_instance_valid(piece) and not bool(piece.get("is_output")):
			n += 1
	return n


func has_output() -> bool:
	return _output != null and is_instance_valid(_output)


func consume_parts() -> void:
	_held = null
	var kept: Array[RigidBody3D] = []
	for piece: RigidBody3D in _pieces:
		if not is_instance_valid(piece):
			continue
		if bool(piece.get("is_output")):
			kept.append(piece)
			continue
		piece.queue_free()
	_pieces = kept


func drop_all_into_hopper() -> void:
	var hopper := _hopper()
	if hopper == null:
		return
	var origin := hopper.global_position
	var i := 0
	for piece: RigidBody3D in _pieces:
		if not is_instance_valid(piece) or bool(piece.get("is_output")):
			continue
		var ox := (i % 3) * 0.08 - 0.08
		var oz := (i / 3) * 0.08 - 0.04
		var at := origin + Vector3(ox, 0.08, oz)
		if _count > 1:
			# A batch: 3 x 3 a layer over the plate, layers 0.1 m apart.
			at = origin + table.global_basis * Vector3((i % 3) * 0.13 - 0.13,
				0.08 + (i / 9) * 0.1, ((i / 3) % 3) * 0.13 - 0.13)
		piece.global_position = at
		piece.sleeping = true
		i += 1


func play_smelt() -> float:
	_smelting = true
	_half_done = false
	_held = null
	var player := _anim()
	var anim_name := StringName(str(table.get("smelt_animation")))
	var length := 1.0
	if player != null:
		if not player.has_animation(anim_name):
			var list := player.get_animation_list()
			if not list.is_empty():
				anim_name = StringName(list[0])
		if player.has_animation(anim_name):
			player.play(anim_name)
			length = maxf(player.current_animation_length, 0.2)
	return length


func _process(_delta: float) -> void:
	# Only a held piece follows the cursor: idle otherwise until one is picked.
	if _held == null or not is_instance_valid(_held):
		set_process(false)
		return
	if _held.has_method("follow"):
		var point := _pad_aim if _pad_aim != Vector3.INF else _cursor_on_table()
		if point != Vector3.INF:
			var lift := 0.06
			if _held.has_method("extent_y"):
				lift = float(_held.call("extent_y")) + 0.02
			_held.call("follow", point + Vector3(0.0, lift, 0.0))


func _on_press() -> bool:
	if has_output():
		var hit := _ray_piece()
		if hit != null and _outputs.has(hit):
			_take_output()
			return true
	if _hit_pad():
		table.call("request_smelt")
		return true
	var piece := _ray_piece()
	if piece != null and not bool(piece.get("is_output")):
		_held = piece
		set_process(true)
		if piece.has_method("grab"):
			piece.call("grab")
		return true
	return false


func _on_release() -> void:
	_pad_aim = Vector3.INF
	if _held == null or not is_instance_valid(_held):
		_held = null
		return
	if _held.has_method("drop"):
		_held.call("drop")
	_held = null


# --------------------------------------------------------------------------
# Controller: no cursor. The crafting window walks a focus over
# [method pad_parts], the pad and the result, A picks a part up, the left stick
# carries it over the bench ([method pad_carry]) and A puts it down.
# --------------------------------------------------------------------------

## Loose parts the pad can pick up (not the held one, not the result).
func pad_parts() -> Array[RigidBody3D]:
	var out: Array[RigidBody3D] = []
	if _smelting or _taking:
		return out
	for piece: RigidBody3D in _pieces:
		if is_instance_valid(piece) and piece != _held and not bool(piece.get("is_output")) 				and not piece.is_queued_for_deletion():
			out.append(piece)
	return out


## The part in hand (mouse or pad), or null.
func held_part() -> RigidBody3D:
	return _held if _held != null and is_instance_valid(_held) else null


## The finished item waiting on the bench (null while it flies to the bag).
func output_part() -> RigidBody3D:
	return _output if has_output() and not _taking else null


## True while the smelt clip plays or the result flies to the bag.
func pad_locked() -> bool:
	return _smelting or _taking


## Picks [param piece] up for the pad; it follows [method pad_carry].
func pad_grab(piece: RigidBody3D) -> bool:
	if piece == null or not is_instance_valid(piece) or not _pieces.has(piece) 			or bool(piece.get("is_output")) or _smelting or _taking:
		return false
	if _held != null and _held != piece:
		_on_release()
	_held = piece
	set_process(true)
	_pad_aim = _clamp_to_table(piece.global_position)
	if piece.has_method("grab"):
		piece.call("grab")
	return true


## Moves the pad's held part [param world_step] (metres, any height) over the
## bench, kept inside the work area.
func pad_carry(world_step: Vector3) -> void:
	if held_part() == null:
		return
	if _pad_aim == Vector3.INF:
		_pad_aim = _clamp_to_table(_held.global_position)
	_pad_aim = _clamp_to_table(_pad_aim + Vector3(world_step.x, 0.0, world_step.z))


## Where the pad's held part is headed on the bench (INF: none).
func pad_aim() -> Vector3:
	return _pad_aim


## Puts the held part down where it is (pad A / B).
func pad_drop() -> void:
	if held_part() != null:
		_on_release()
	_pad_aim = Vector3.INF


## The pad pressed: what LMB on it does (smelt; refused until the plate is full).
func pad_smelt() -> void:
	if _smelting or _taking or has_output():
		return
	pad_drop()
	table.call("request_smelt")


## Bags the finished item, as a click on it does.
func pad_take() -> void:
	_take_output()


func _take_output() -> void:
	if _output == null or not is_instance_valid(_output) or _taking:
		return
	_taking = true
	_held = null
	var dest := table.global_position + Vector3(0.0, 1.2, 0.0)
	var player := table.get_tree().get_first_node_in_group(&"local_player") as Node3D
	if player != null:
		dest = player.global_position + Vector3(0.0, 1.15, 0.0)
	# A click on any result of a batch bags them all; the last flight asks.
	var flying := output_parts()
	if not flying.has(_output):
		flying.push_front(_output)
	for i in flying.size():
		var piece := flying[i]
		var done := _finish_take if i == flying.size() - 1 else Callable()
		if piece.has_method("fly_into"):
			piece.call("fly_into", dest, done)
		elif done.is_valid():
			done.call()


func _finish_take() -> void:
	_taking = false
	if table != null and table.has_method("request_take"):
		table.call("request_take")


func _spawn_piece(id: StringName, world: Vector3, output: bool) -> RigidBody3D:
	var piece: RigidBody3D = PIECE_SCRIPT.new() as RigidBody3D
	piece.call("setup", id, table, output)
	table.add_child(piece)
	piece.global_position = world
	_pieces.append(piece)
	return piece


func _script_matches(node: Node, script: Script) -> bool:
	if node == null or script == null:
		return false
	var attached := node.get_script() as Script
	if attached == null:
		return false
	return attached == script or attached.resource_path == script.resource_path


func _is_piece(node: Node) -> bool:
	return _script_matches(node, PIECE_SCRIPT)


func _is_spot(node: Node) -> bool:
	return _script_matches(node, SPAWN_SCRIPT)


func _spots_for(id: StringName) -> Array[Marker3D]:
	var out: Array[Marker3D] = []
	if table == null:
		return out
	for node: Node in table.find_children("*", "Marker3D", true, false):
		if not _is_spot(node) or bool(node.get("is_output")):
			continue
		if StringName(str(node.get("item_id"))) == id:
			out.append(node as Marker3D)
	out.sort_custom(func(a: Marker3D, b: Marker3D) -> bool:
		return a.name < b.name)
	return out


func _output_spot() -> Marker3D:
	if table == null:
		return null
	for node: Node in table.find_children("*", "Marker3D", true, false):
		if _is_spot(node) and bool(node.get("is_output")):
			return node as Marker3D
	return null


func _fallback_pos(id: StringName, index: int) -> Vector3:
	var h := 0.35 * (hash(String(id)) % 10) / 10.0 - 0.18
	return (table as Node3D).global_position + Vector3(-0.35 + index * 0.12, 1.02, h)


func _hopper() -> Area3D:
	if table == null:
		return null
	return table.get_node_or_null(^"Hopper") as Area3D


func _pad() -> CollisionObject3D:
	if table == null:
		return null
	return table.get_node_or_null(^"SmeltPad") as CollisionObject3D


func _hit_pad() -> bool:
	var pad := _pad()
	if pad == null:
		return false
	var col := _ray_collider()
	if col == null:
		return false
	return col == pad or pad.is_ancestor_of(col) or col == pad.get_parent()


func _ray_piece() -> RigidBody3D:
	var col := _ray_collider()
	var n := col as Node
	while n != null:
		if n is RigidBody3D and _is_piece(n):
			return n as RigidBody3D
		n = n.get_parent()
	return _near_cursor_piece()


func _near_cursor_piece() -> RigidBody3D:
	var cam := _camera()
	if cam == null:
		return null
	var mouse := cam.get_viewport().get_mouse_position()
	var best: RigidBody3D = null
	var best_d := 42.0
	for piece: RigidBody3D in _pieces:
		if not is_instance_valid(piece):
			continue
		if cam.is_position_behind(piece.global_position):
			continue
		var d := cam.unproject_position(piece.global_position).distance_to(mouse)
		if d < best_d:
			best_d = d
			best = piece
	return best if best_d < 48.0 else null


func _ray_collider() -> Node:
	var cam := _camera()
	if cam == null or table == null:
		return null
	var mouse := cam.get_viewport().get_mouse_position()
	var origin := cam.project_ray_origin(mouse)
	var dir := cam.project_ray_normal(mouse)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * 8.0)
	query.collision_mask = 16 | 64
	query.collide_with_areas = true
	query.collide_with_bodies = true
	var hit := table.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return null
	return hit.get("collider") as Node


func _cursor_on_table() -> Vector3:
	var cam := _camera()
	if cam == null or table == null:
		return Vector3.INF
	var mouse := cam.get_viewport().get_mouse_position()
	var origin := cam.project_ray_origin(mouse)
	var dir := cam.project_ray_normal(mouse)
	if absf(dir.y) < 0.001:
		return Vector3.INF
	var surface := float(table.get("surface_y"))
	var plane_y := table.global_position.y + surface
	var t := (plane_y - origin.y) / dir.y
	if t < 0.05:
		return Vector3.INF
	return _clamp_to_table(origin + dir * t)


## [param point] on the bench surface, inside the work area the held part is
## kept to.
func _clamp_to_table(point: Vector3) -> Vector3:
	var local := table.to_local(point)
	local.x = clampf(local.x, -HALF_X, HALF_X)
	local.z = clampf(local.z, -HALF_Z, HALF_Z)
	local.y = float(table.get("surface_y"))
	return table.to_global(local)


func _camera() -> Camera3D:
	if table == null or not table.is_inside_tree():
		return null
	var player := table.get_tree().get_first_node_in_group(&"local_player")
	if player == null:
		return null
	return player.get("camera") as Camera3D


func _anim() -> AnimationPlayer:
	if table == null:
		return null
	return table.find_child("AnimationPlayer", true, false) as AnimationPlayer


func _rewind_anim() -> void:
	var player := _anim()
	if player == null:
		return
	player.stop()
	if player.has_animation(&"RESET"):
		player.play(&"RESET")
		player.seek(0.0, true)
		player.stop()
	elif player.has_animation(StringName(str(table.get("smelt_animation")))):
		player.play(StringName(str(table.get("smelt_animation"))))
		player.seek(0.0, true)
		player.stop()


func _ensure_smoke() -> void:
	if table == null:
		return
	_smoke = table.get_node_or_null(^"SmokeVfx") as GPUParticles3D
	if _smoke == null:
		_smoke = GPUParticles3D.new()
		_smoke.name = "SmokeVfx"
		table.add_child(_smoke)
		_smoke.position = Vector3(0.35, 1.15, 0.0)
	_smoke.emitting = false
	_smoke.one_shot = true
	_smoke.amount = 64
	_smoke.lifetime = 1.15
	_smoke.explosiveness = 0.72
	_smoke.randomness = 0.45
	_smoke.fixed_fps = 20
	_smoke.interpolate = true
	_smoke.local_coords = false
	_smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_smoke.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_smoke.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD
	_smoke.visibility_aabb = AABB(Vector3(-0.5, -0.1, -0.5), Vector3(1.0, 1.4, 1.0))
	_smoke.extra_cull_margin = 1.5
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.018, 0.018)
	var draw_mat := StandardMaterial3D.new()
	draw_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	draw_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	draw_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	draw_mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	draw_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	draw_mat.vertex_color_use_as_albedo = true
	draw_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	draw_mat.albedo_color = Color(0.72, 0.72, 0.74, 0.9)
	mesh.material = draw_mat
	_smoke.draw_pass_1 = mesh
	var proc := ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	proc.emission_sphere_radius = 0.04
	proc.direction = Vector3(0.0, 1.0, 0.0)
	proc.spread = 28.0
	proc.initial_velocity_min = 0.22
	proc.initial_velocity_max = 0.62
	proc.gravity = Vector3(0.0, 0.55, 0.0)
	proc.damping_min = 0.15
	proc.damping_max = 0.45
	proc.scale_min = 0.7
	proc.scale_max = 1.15
	proc.color = Color(0.7, 0.7, 0.72, 0.95)
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	grad.colors = PackedColorArray([
		Color(0.82, 0.82, 0.84, 1.0),
		Color(0.58, 0.58, 0.6, 0.7),
		Color(0.4, 0.4, 0.42, 0.0),
	])
	var ramp := GradientTexture1D.new()
	ramp.gradient = grad
	proc.color_ramp = ramp
	_smoke.process_material = proc


func emit_smoke() -> void:
	_set_smoke(true)


func _set_smoke(on: bool) -> void:
	_ensure_smoke()
	if _smoke == null:
		return
	if on:
		_smoke.restart()
		_smoke.emitting = true
	else:
		_smoke.emitting = false
