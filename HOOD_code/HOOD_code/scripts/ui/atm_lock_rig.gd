extends LockRig

## ATM breach box: the machine's lock housing cut in half from the front, so
## we look inside. One row per bar, top to bottom: a rail with a green tumbler
## on it. The pick (an awl, its tip a thin white feeler) sweeps across the
## active row. A set tumbler turns white and slides along its rail into the
## bay at the left wall (the unlocked side). A snap flashes the cut edges red
## and every tumbler slides back out to its new spot, green again. Posed by
## [AtmBreachWindow].

const AWL_SCENE := preload("res://assets/items/Awl.glb")
const AWL_ALBEDO := preload("res://assets/items/Awl_awl.jpg")
## Worn metal (a 64 px cut of the shop wall metal) on the housing, sampled
## nearest and tinted dark.
const METAL := preload("res://assets/UI/Locks/atm_metal.png")

const WIDTH := 0.3
const DEPTH := 0.09
const WALL := 0.008
const ROW_PITCH := 0.046
const ROW_PAD := 0.014
const BLOCK_H := 0.02
const BLOCK_D := 0.022
const RAIL_D := 0.03
const SIDE_PAD := 0.006
const BAY_PAD := 0.014
const SLIDE_SECONDS := 0.42
const RESET_SECONDS := 0.34
const SHELL := Color(0.1, 0.17, 0.34)
const CUT := Color(0.6, 0.6, 0.58)
const SET_WHITE := Color(1.0, 1.0, 0.97)

var _rows := 0
var _height := 0.0
var _zone_width := 0.14
var _bay := 0.0
var _track_x0 := 0.0
var _track_len := 0.0
var _blocks: Array[MeshInstance3D] = []
var _block_mats: Array[StandardMaterial3D] = []
var _rail_mats: Array[StandardMaterial3D] = []
var _block_tweens: Array[Tween] = []
var _cut_mats: Array[StandardMaterial3D] = []
var _pick: Node3D
var _shown_stage := -1
var _box: Node3D


func _init() -> void:
	cam_offset = Vector3(0.0, -0.018, -0.36)
	cam_tilt = Vector3(-8.0, 12.0, 0.0)
	dock_local = Vector3(0.0, -0.11, 0.0)
	stock_local = Vector3(-WIDTH * 0.5 - 0.15, 0.06, -DEPTH * 0.5)
	fill_energy = 0.9
	fill_at = Vector3(0.04, 0.1, 0.25)


func _build() -> void:
	_box = Node3D.new()
	_box.name = "Box"
	add_child(_box)
	_pick = Node3D.new()
	_pick.name = "Pick"
	add_child(_pick)
	_mount_tool(_pick, AWL_SCENE, 0.13, AWL_ALBEDO, Vector3(-30.0, -10.0, 0.0))
	_add_box(_pick, "Feeler", Vector3(0.0026, BLOCK_H + 0.012, 0.002), _glow(Color.WHITE, 1.4),
		Vector3(0.0, 0.0, 0.002))


## Builds the box for [param zones].size() rows (first call) or slides every
## tumbler back out to its new spot, green again (after a snap).
func set_zones(zones: Array[float], zone_width: float) -> void:
	if _rows != zones.size():
		_build_box(zones.size(), zone_width)
	for i in _rows:
		_slide(i, _zone_x(zones[i]), RESET_SECONDS, Tween.TRANS_QUART, 0.0)
		set_glow(_block_mats[i], UITheme.GOOD, 0.3)
	_shown_stage = -1


## Tumbler [param index] set: white, then it slides into the left bay.
func mark_set(index: int) -> void:
	if index < 0 or index >= _rows:
		return
	set_glow(_block_mats[index], SET_WHITE, 3.0)
	var block := _blocks[index]
	block.scale = Vector3.ONE * 1.18
	block.create_tween().tween_property(block, ^"scale", Vector3.ONE, 0.18) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	var mat := _block_mats[index]
	create_tween().tween_method(func(g: float) -> void: set_glow(mat, SET_WHITE, g), 3.0, 1.1, 0.4)
	_slide(index, _bay_x(), SLIDE_SECONDS, Tween.TRANS_CUBIC, 0.06)


## Pick over [param t] (0..1 along the track) on row [param stage].
func set_tick(stage: int, t: float, cracked: bool, shake: float) -> void:
	if _rows == 0:
		return
	var row := clampi(stage, 0, _rows - 1)
	if stage != _shown_stage:
		_shown_stage = stage
		_light_rows(stage, cracked)
	var x := _track_x0 + clampf(t, 0.0, 1.0) * _track_len
	var wobble := sin(Time.get_ticks_msec() * 0.08) * shake * 0.004
	_pick.position = Vector3(x + wobble, _row_y(row), _front_z() + 0.004)
	_pick.visible = not cracked


## Cut edges glow: [param amount] 0..1 of [param color].
func set_flash(color: Color, amount: float) -> void:
	var a := clampf(amount, 0.0, 1.0)
	for mat: StandardMaterial3D in _cut_mats:
		mat.emission = CUT.lerp(color, a)
		mat.emission_energy_multiplier = lerpf(0.35, 2.4, a)


func _light_rows(stage: int, cracked: bool) -> void:
	for i in _rows:
		var active := i == stage and not cracked
		set_glow(_rail_mats[i], Color(0.85, 0.85, 0.8) if active else Color(0.2, 0.2, 0.22),
			0.9 if active else 0.1)
		if i >= stage and not cracked:
			set_glow(_block_mats[i], UITheme.GOOD, 1.3 if active else 0.3)


func _build_box(rows: int, zone_width: float) -> void:
	for child: Node in _box.get_children():
		child.queue_free()
	_blocks.clear()
	_block_mats.clear()
	_rail_mats.clear()
	_block_tweens.clear()
	_cut_mats.clear()
	_rows = rows
	_zone_width = zone_width
	_height = float(rows) * ROW_PITCH + ROW_PAD * 2.0 + WALL * 2.0
	var inner_w := WIDTH - WALL * 2.0
	var usable := inner_w - SIDE_PAD * 2.0
	# Bay + track fill the inside: bay = one tumbler + pad, track = the rest.
	_bay = (zone_width * usable + BAY_PAD) / (1.0 + zone_width)
	_track_len = usable - _bay
	_track_x0 = -inner_w * 0.5 + SIDE_PAD + _bay
	var h := _height
	var shell := wear(_paint(SHELL, 0.6), METAL)
	var back := wear(_paint(Color(0.09, 0.1, 0.12), 0.85), METAL)
	_add_box(_box, "Back", Vector3(WIDTH, h, WALL), back, Vector3(0, 0, -DEPTH * 0.5 + WALL * 0.5))
	_add_box(_box, "Top", Vector3(WIDTH, WALL, DEPTH), shell, Vector3(0, h * 0.5 - WALL * 0.5, 0))
	_add_box(_box, "Bottom", Vector3(WIDTH, WALL, DEPTH), shell, Vector3(0, -h * 0.5 + WALL * 0.5, 0))
	_add_box(_box, "Left", Vector3(WALL, h, DEPTH), shell, Vector3(-WIDTH * 0.5 + WALL * 0.5, 0, 0))
	_add_box(_box, "Right", Vector3(WALL, h, DEPTH), shell, Vector3(WIDTH * 0.5 - WALL * 0.5, 0, 0))
	# Bare metal where the housing was cut open.
	var z := DEPTH * 0.5 + 0.0008
	for cut: Array in [
			["CutTop", Vector3(WIDTH, WALL, 0.0016), Vector3(0, h * 0.5 - WALL * 0.5, z)],
			["CutBottom", Vector3(WIDTH, WALL, 0.0016), Vector3(0, -h * 0.5 + WALL * 0.5, z)],
			["CutLeft", Vector3(WALL, h, 0.0016), Vector3(-WIDTH * 0.5 + WALL * 0.5, 0, z)],
			["CutRight", Vector3(WALL, h, 0.0016), Vector3(WIDTH * 0.5 - WALL * 0.5, 0, z)]]:
		var mat := _glow(CUT, 0.35)
		mat.metallic = 0.8
		wear(mat, METAL)
		_cut_mats.append(mat)
		_add_box(_box, String(cut[0]), cut[1] as Vector3, mat, cut[2] as Vector3)
	# The bay: a lighter panel on the back wall, the unlocked side.
	_add_box(_box, "Bay", Vector3(_bay, h - WALL * 2.0 - 0.006, 0.0012), wear(_paint(Color(0.24, 0.25, 0.26), 0.7), METAL),
		Vector3(_bay_x(), 0, -DEPTH * 0.5 + WALL + 0.0006))
	for i in rows:
		var y := _row_y(i)
		var rail_mat := _glow(Color(0.2, 0.2, 0.22), 0.1)
		rail_mat.metallic = 0.7
		_rail_mats.append(rail_mat)
		_add_box(_box, "Rail%d" % i, Vector3(usable, 0.003, RAIL_D), rail_mat,
			Vector3(-inner_w * 0.5 + SIDE_PAD + usable * 0.5, y - BLOCK_H * 0.5 - 0.0015,
				-DEPTH * 0.5 + WALL + RAIL_D * 0.5))
		var mat := _glow(UITheme.GOOD, 0.3)
		_block_mats.append(mat)
		var block := _add_box(_box, "Tumbler%d" % i, Vector3(zone_width * _track_len, BLOCK_H, BLOCK_D), mat,
			Vector3(_bay_x(), y, _block_z()))
		_blocks.append(block)
		_block_tweens.append(null)
	dock_local = Vector3(0.0, -h * 0.5 - 0.01, DEPTH * 0.5)


func _slide(index: int, x: float, seconds: float, trans: Tween.TransitionType, delay: float) -> void:
	var old := _block_tweens[index]
	if old != null and old.is_valid():
		old.kill()
	var t := create_tween()
	t.tween_interval(delay)
	t.tween_property(_blocks[index], ^"position:x", x, seconds).set_trans(trans).set_ease(Tween.EASE_OUT)
	_block_tweens[index] = t


func _row_y(i: int) -> float:
	return _height * 0.5 - WALL - ROW_PAD - ROW_PITCH * (float(i) + 0.5)


func _zone_x(start: float) -> float:
	return _track_x0 + (start + _zone_width * 0.5) * _track_len


func _bay_x() -> float:
	return _track_x0 - _bay * 0.5


func _block_z() -> float:
	return -DEPTH * 0.5 + WALL + BLOCK_D * 0.5 + 0.002


func _front_z() -> float:
	return _block_z() + BLOCK_D * 0.5
