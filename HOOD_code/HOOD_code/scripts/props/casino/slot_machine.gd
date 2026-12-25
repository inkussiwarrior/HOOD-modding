extends StaticBody3D

## Lucky 14 slot machine. Wraps one of the CASINO SlotMachine models and draws
## a 3x3 reel face into material surface 2 (the screen) through a SubViewport.
## Between spins the screen is the bet picker: the wheel steps the stake by
## [constant BET_STEP] between [member bet] and [member max_bet] while the
## machine is focused, and E pays it in cash and spins. Five lines (three rows
## and both diagonals) pay on three of a kind. The server rolls and pays;
## every peer animates the reels and plays the result: a win bounces the
## machine, throws confetti and floats the amount; both results sweep a light
## round the screen (green win, red loss). The model's base centre sits on the
## node origin and the screen faces local -X.

const MODELS := [
	"res://assets/Furniture/CASINO/SlotMachine1.glb",
	"res://assets/Furniture/CASINO/SlotMachine2.glb",
	"res://assets/Furniture/CASINO/SlotMachine3.glb",
]
const SCREEN_SURFACE := 2
const FACE_SIZE := Vector2i(256, 128)
## Cherry, lemon, bell, bar, seven, diamond. Weights out of 100; pays are bet
## multipliers per winning line. Five lines put the return near 90%.
const WEIGHTS: Array[int] = [30, 25, 18, 14, 9, 4]
const PAYS: Array[int] = [2, 3, 6, 10, 20, 40]
const LINES := [[0, 1, 2], [3, 4, 5], [6, 7, 8], [0, 4, 8], [6, 4, 2]]
const REEL_STOP := [1.0, 1.4, 1.8]
const SPIN_SECONDS := 2.1
## One wheel notch on the bet picker. Stakes snap to multiples of it, except
## the machine's own floor ([member bet]).
const BET_STEP := 10
## Idle screen blink period, and how close the camera must be for it to redraw.
const IDLE_BLINK := 0.45
const IDLE_VIEW_RANGE := 14.0
## Input hints source while the machine is focused.
const HINT_SOURCE := &"slots"
## Win feedback: the machine's bounce, the confetti and the floating amount.
const BOUNCE_SECONDS := 1.0
const BURST_AMOUNT := 70
const BURST_LIFE := 1.3

## One screen shader for every machine (one compile, one pipeline).
static var _screen_shader: Shader
## The machine whose wheel hint is up (focus can move straight to the next one).
static var _hint_owner: Node
## Confetti look, built once and shared by every burst.
static var _burst_mesh: BoxMesh
static var _burst_mat: StandardMaterial3D
static var _burst_colors: Gradient
static var _burst_fade: Curve

const SCREEN_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled;
uniform sampler2D face : source_color, filter_nearest;
uniform vec3 map_s = vec3(1.0, 0.0, 0.0);
uniform vec3 map_t = vec3(0.0, 1.0, 0.0);
void fragment() {
	vec3 uv = vec3(UV, 1.0);
	vec2 st = clamp(vec2(dot(map_s, uv), dot(map_t, uv)), 0.0, 1.0);
	vec3 col = texture(face, st).rgb;
	col *= 0.88 + 0.12 * step(0.5, fract(st.y * 64.0));
	ALBEDO = col;
}
"""

@export_range(1, 3) var variant := 1
## The lowest stake, and where the picker starts.
@export var bet := 10
## The highest stake the picker reaches (never below [member bet]).
@export var max_bet := 500
@export var model_scale := 0.7

var _busy_until := 0
var _face: SlotFace
var _viewport: SubViewport
var _spin_t := -1.0
var _idle_t := 0.0
var _tick_t := 0.0
## This peer's picked stake (each player picks their own).
var _stake := 10
## Server: the stake each peer last picked, by peer id.
var _stakes := {}
var _focused := false
var _model: Node3D
var _model_home := Vector3.ZERO
var _model_scale := Vector3.ONE
var _bounce: Tween
## Screen centre in local space (where the confetti and the amount come from).
var _screen_center := Vector3(-0.3, 1.2, 0.0)


func _ready() -> void:
	add_to_group(&"casino_slot")
	collision_layer = 1
	collision_mask = 0
	_stake = clamp_stake(bet)
	var box := _build_model()
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var shape := BoxShape3D.new()
	shape.size = box.size
	col.shape = shape
	col.position = box.get_center()
	add_child(col)
	var interact := Interactable.new()
	interact.name = "Interactable"
	interact.display_name = "Slot Machine"
	interact.verb = "Spin"
	interact.max_distance = 2.6
	interact.punch_on_interact = false
	interact.sound_on_interact = &""
	# The stake is on the screen right above the prompt.
	interact.prompt_provider = func(_p: Node) -> String: return "Spin"
	var hit := CollisionShape3D.new()
	var hit_shape := BoxShape3D.new()
	hit_shape.size = Vector3(0.6, 1.4, box.size.z)
	hit.shape = hit_shape
	hit.position = Vector3(box.position.x - 0.15, box.size.y * 0.45, box.get_center().z)
	interact.add_child(hit)
	add_child(interact)
	interact.interacted.connect(_on_interacted)
	interact.focus_changed.connect(_on_focus_changed)
	# Out of step with the other machines, so their screens never redraw together.
	_idle_t = randf() * IDLE_BLINK
	set_process(_face != null)
	set_process_input(false)


func _exit_tree() -> void:
	_on_focus_changed(false)


## Instances the model, centres its base on the origin and wires the screen.
## Returns the model bounds in local space.
func _build_model() -> AABB:
	var scene := load(MODELS[clampi(variant, 1, 3) - 1]) as PackedScene
	if scene == null:
		return AABB(Vector3(-0.38, 0, -0.45), Vector3(0.76, 2.3, 0.9))
	var model := scene.instantiate() as Node3D
	model.name = "Model"
	model.scale = Vector3.ONE * model_scale
	# Out of the casino's furniture bake: the machine bounces on a win, and
	# the screen keeps its own material.
	model.set_meta(BuildingInterior.SHOP_FIXTURE, &"casino_slot")
	add_child(model)
	var inv := global_transform.affine_inverse()
	var box := AABB()
	var first := true
	var meshes: Array[MeshInstance3D] = []
	for node: Node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		meshes.append(mi)
		var b := (inv * mi.global_transform) * mi.mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	var shift := Vector3(-box.get_center().x, -box.position.y, -box.get_center().z)
	model.position += shift
	box.position += shift
	_model = model
	_model_home = model.position
	_model_scale = model.scale
	_screen_center = Vector3(box.position.x, box.size.y * 0.62, box.get_center().z)
	if DisplayServer.get_name() != "headless":
		for mi in meshes:
			if mi.mesh.get_surface_count() > SCREEN_SURFACE:
				_wire_screen(mi, inv)
				break
	return box


func _wire_screen(mi: MeshInstance3D, inv: Transform3D) -> void:
	var arrays := mi.mesh.surface_get_arrays(SCREEN_SURFACE)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: Variant = arrays[Mesh.ARRAY_TEX_UV]
	if verts.size() < 3 or uvs == null or (uvs as PackedVector2Array).size() != verts.size():
		return
	var uv: PackedVector2Array = uvs
	var xf := inv * mi.global_transform
	var pts: Array[Vector3] = []
	var mid := Vector3.ZERO
	for v in verts:
		pts.append(xf * v)
		mid += xf * v
	_screen_center = mid / float(verts.size())
	# Seen from -X, screen right is +Z.
	var right := Vector3.BACK
	var s_lo := INF
	var s_hi := -INF
	var t_lo := INF
	var t_hi := -INF
	for p in pts:
		s_lo = minf(s_lo, p.dot(right))
		s_hi = maxf(s_hi, p.dot(right))
		t_lo = minf(t_lo, p.y)
		t_hi = maxf(t_hi, p.y)
	if s_hi - s_lo < 0.001 or t_hi - t_lo < 0.001:
		return
	var picks := _non_collinear(uv)
	if picks.is_empty():
		return
	var us := Vector3.ZERO
	var vs := Vector3.ZERO
	var s_vec := Vector3.ZERO
	var t_vec := Vector3.ZERO
	for k in 3:
		var i: int = picks[k]
		us[k] = uv[i].x
		vs[k] = uv[i].y
		s_vec[k] = (pts[i].dot(right) - s_lo) / (s_hi - s_lo)
		t_vec[k] = (t_hi - pts[i].y) / (t_hi - t_lo)
	# Rows are (u, v, 1) per picked vertex; solving gives st = map . (u, v, 1).
	var m := Basis(us, vs, Vector3.ONE)
	if absf(m.determinant()) < 1e-9:
		return
	var solve := m.inverse()

	_viewport = SubViewport.new()
	_viewport.name = "Face"
	_viewport.size = FACE_SIZE
	_viewport.disable_3d = true
	_viewport.transparent_bg = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(_viewport)
	_face = SlotFace.new()
	_face.size = Vector2(FACE_SIZE)
	_face.reset(_roll())
	_viewport.add_child(_face)
	_sync_face_stake()

	if _screen_shader == null:
		_screen_shader = Shader.new()
		_screen_shader.code = SCREEN_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = _screen_shader
	mat.set_shader_parameter(&"face", _viewport.get_texture())
	mat.set_shader_parameter(&"map_s", solve * s_vec)
	mat.set_shader_parameter(&"map_t", solve * t_vec)
	mi.set_surface_override_material(SCREEN_SURFACE, mat)


func _non_collinear(uv: PackedVector2Array) -> Array:
	for a in uv.size():
		for b in range(a + 1, uv.size()):
			for c in range(b + 1, uv.size()):
				var area := (uv[b] - uv[a]).cross(uv[c] - uv[a])
				if absf(area) > 1e-7:
					return [a, b, c]
	return []


# --------------------------------------------------------------------------
# Stake (the bet picker)
# --------------------------------------------------------------------------

func clamp_stake(stake: int) -> int:
	return clampi(stake, bet, maxi(max_bet, bet))


## The stake one picker step from [param stake]: up or down to the next
## multiple of [constant BET_STEP], kept inside the machine's range.
func stepped_stake(stake: int, dir: int) -> int:
	var next := (floori(stake / float(BET_STEP)) + 1) * BET_STEP if dir > 0 \
		else (ceili(stake / float(BET_STEP)) - 1) * BET_STEP
	return clamp_stake(next)


## This peer's picked stake.
func local_stake() -> int:
	return _stake


## Local: one wheel notch on the picker. Ignored while the reels spin.
func step_stake(dir: int) -> void:
	if _spin_t >= 0.0 or Time.get_ticks_msec() < _busy_until:
		return
	var next := stepped_stake(_stake, dir)
	if _face != null:
		_face.press(dir, next != _stake)
	if next == _stake:
		_redraw()
		return
	_stake = next
	Sfx.play_ui(&"ui_click", -14.0)
	_sync_face_stake()
	_send_stake()


func _sync_face_stake() -> void:
	if _face == null:
		return
	_face.stake = _stake
	_face.can_less = _stake > clamp_stake(bet)
	_face.can_more = _stake < clamp_stake(max_bet)
	_face.show_bet()
	_redraw()


func _send_stake() -> void:
	var player := UIManager.local_player as Player
	if NetUtil.is_server(self):
		_stakes[player.peer_id if player != null else 1] = _stake
	else:
		_rpc_stake.rpc_id(1, _stake)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_stake(stake: int) -> void:
	if not NetUtil.is_server(self):
		return
	_stakes[multiplayer.get_remote_sender_id()] = clamp_stake(stake)


func _on_focus_changed(focused: bool) -> void:
	_focused = focused
	set_process_input(focused)
	if focused:
		_hint_owner = self
		InputHints.publish(HINT_SOURCE, [["hotbar_prev", "Bet"]], "", UIThemeClassic.TEXT, 1)
	elif _hint_owner == self:
		_hint_owner = null
		InputHints.clear(HINT_SOURCE)


## The wheel steps the stake while the crosshair is on the machine (up for
## more), instead of changing the quick slot.
func _input(event: InputEvent) -> void:
	if not _focused or not UIManager.gameplay_has_focus():
		return
	var up := event.is_action_pressed(&"hotbar_prev")
	if not up and not event.is_action_pressed(&"hotbar_next"):
		return
	step_stake(1 if up else -1)
	get_viewport().set_input_as_handled()


# --------------------------------------------------------------------------
# Server
# --------------------------------------------------------------------------

func _on_interacted(node: Node) -> void:
	var player := node as Player
	if player == null:
		return
	var now := Time.get_ticks_msec()
	if now < _busy_until:
		_tell(player, "Still spinning.", UIManager.ToastKind.WARN)
		return
	var stake := clamp_stake(int(_stakes.get(player.peer_id, bet)))
	if not GameState.try_spend(stake, player):
		_tell(player, "Need %s in cash." % GameState.format_money(stake), UIManager.ToastKind.WARN)
		return
	var grid := _roll()
	var scored := score(grid, stake)
	var win: int = scored[0]
	_busy_until = now + int(SPIN_SECONDS * 1000.0) + 250
	_rpc_spin.rpc(grid, win, int(scored[1]), stake)
	if win > 0:
		# Paid as the reels stop, when every peer pops the amount.
		var ref: WeakRef = weakref(player)
		get_tree().create_timer(SPIN_SECONDS).timeout.connect(func() -> void:
			var p := ref.get_ref() as Player
			if p == null or not is_instance_valid(p):
				return
			# Only the winnings count as earned; the stake was the player's.
			GameState.add_money(win, p, false)
			GameState.note_earned(win - stake))


func _roll() -> PackedInt32Array:
	var grid := PackedInt32Array()
	for i in 9:
		var r := randi() % 100
		var sym := 0
		while sym < WEIGHTS.size() - 1 and r >= WEIGHTS[sym]:
			r -= WEIGHTS[sym]
			sym += 1
		grid.append(sym)
	return grid


## [win, line_mask] for a 3x3 grid (index = row * 3 + column).
static func score(grid: PackedInt32Array, stake: int) -> Array:
	var win := 0
	var mask := 0
	for li in LINES.size():
		var line: Array = LINES[li]
		var sym := grid[line[0]]
		if grid[line[1]] == sym and grid[line[2]] == sym:
			win += stake * PAYS[sym]
			mask |= 1 << li
	return [win, mask]


func _tell(player: Player, text: String, kind: int) -> void:
	if player.is_local:
		_rpc_tell(text, kind)
	elif multiplayer.multiplayer_peer != null:
		_rpc_tell.rpc_id(player.peer_id, text, kind)


@rpc("authority", "call_remote", "reliable")
func _rpc_tell(text: String, kind: int) -> void:
	@warning_ignore("int_as_enum_without_cast")
	UIManager.toast(text, kind, 2.4)


# --------------------------------------------------------------------------
# All peers
# --------------------------------------------------------------------------

@rpc("authority", "call_local", "reliable")
func _rpc_spin(grid: PackedInt32Array, win: int, mask: int, stake: int) -> void:
	Sfx.play_at(&"place", self, -6.0, 1.4)
	if _face == null:
		return
	_face.spin_stake = stake
	_face.start(grid, win, mask)
	_spin_t = 0.0
	_tick_t = 0.0


func _process(delta: float) -> void:
	if _spin_t >= 0.0:
		var before := _spin_t
		_spin_t += delta
		_tick_t -= delta
		for col in 3:
			var at: float = REEL_STOP[col]
			if before < at and _spin_t >= at:
				_face.stop_reel(col)
				Sfx.play_at(&"slot_stop", self, -10.0)
		if _tick_t <= 0.0 and _spin_t < REEL_STOP[2]:
			_tick_t = 0.09
			Sfx.play_at(&"slot_tick", self, -18.0, randf_range(0.95, 1.05))
		_face.advance(delta)
		if _spin_t >= SPIN_SECONDS:
			_spin_t = -1.0
			_face.finish()
			play_result_fx(_face.win)
		_redraw()
		return
	# The result sweep, a picker press flash, the result timing out to the picker.
	if _face.tick(delta):
		if _in_view():
			_redraw()
		return
	_idle_t += delta
	if _idle_t >= IDLE_BLINK:
		_idle_t = 0.0
		# Each redraw renders this machine's screen viewport. Nobody sees the
		# blink from across the room (or from the street above the casino),
		# and sixteen screens redrawn in the same frame were an 8 ms spike
		# every blink while the casino interior was awake.
		if not _in_view():
			return
		_face.blink = not _face.blink
		_redraw()


func _in_view() -> bool:
	var cam := get_viewport().get_camera_3d()
	return cam == null or cam.global_position.distance_squared_to(global_position) \
		<= IDLE_VIEW_RANGE * IDLE_VIEW_RANGE


func _redraw() -> void:
	if _face == null:
		return
	_face.queue_redraw()
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


# --------------------------------------------------------------------------
# Result feedback (every peer)
# --------------------------------------------------------------------------

## The reels have stopped on [param win] (0 for a loss). The screen plays its
## own green / red sweep; a win also bounces the machine, throws confetti
## and floats the amount up off the screen.
func play_result_fx(win: int) -> void:
	# An asleep casino (nobody inside) would freeze the tweens mid-bounce.
	if not can_process():
		return
	if win <= 0:
		Sfx.play_at(&"slot_stop", self, -8.0, 0.55)
		return
	Sfx.play_at(&"slot_win", self, -6.0)
	_play_bounce()
	_burst_confetti()
	_float_amount(win)


## Squash and stretch about the base, settling over [constant BOUNCE_SECONDS].
func _play_bounce() -> void:
	if _model == null:
		return
	if _bounce != null and _bounce.is_valid():
		_bounce.kill()
	_bounce = create_tween()
	if _model.is_physics_interpolated_and_enabled():
		_bounce.set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	var keys: Array[Vector3] = [Vector3(1.1, 0.86, 1.1), Vector3(0.92, 1.14, 0.92),
		Vector3(1.06, 0.95, 1.06)]
	var at := Vector3.ONE
	for k in keys:
		_bounce.tween_method(_set_bounce, at, k, BOUNCE_SECONDS * 0.11)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		at = k
	_bounce.tween_method(_set_bounce, at, Vector3.ONE, BOUNCE_SECONDS * 0.67)\
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)


## Scales the model by [param k] round its base centre (the node origin).
func _set_bounce(k: Vector3) -> void:
	if _model == null:
		return
	_model.scale = _model_scale * k
	_model.position = _model_home * k


func _burst_confetti() -> void:
	# Out of the screen (-X) and up, falling back round the machine.
	win_burst(self, _screen_center + Vector3(-0.06, 0.0, 0.0), Vector3(-0.8, 1.0, 0.0),
		Vector3(0.04, 0.12, 0.2))


## Shared-material confetti ([code]WinBurst[/code]) thrown from [param at]
## (local to [param parent]) along [param direction]; frees itself. The
## roulette table throws the same burst over a winning bet.
static func win_burst(parent: Node3D, at: Vector3, direction: Vector3,
		extents: Vector3 = Vector3(0.04, 0.12, 0.2), amount: int = BURST_AMOUNT) -> CPUParticles3D:
	_ensure_burst_look()
	var fx := CPUParticles3D.new()
	fx.name = "WinBurst"
	fx.amount = amount
	fx.lifetime = BURST_LIFE
	fx.one_shot = true
	fx.explosiveness = 0.85
	fx.randomness = 0.5
	fx.local_coords = false
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	fx.extra_cull_margin = 4.0
	fx.mesh = _burst_mesh
	fx.material_override = _burst_mat
	fx.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	fx.emission_box_extents = extents
	fx.direction = direction
	fx.spread = 55.0
	fx.gravity = Vector3(0.0, -6.5, 0.0)
	fx.initial_velocity_min = 1.6
	fx.initial_velocity_max = 3.4
	fx.damping_min = 0.6
	fx.damping_max = 1.4
	fx.angular_velocity_min = -540.0
	fx.angular_velocity_max = 540.0
	fx.particle_flag_rotate_y = true
	fx.scale_amount_min = 0.7
	fx.scale_amount_max = 1.3
	fx.scale_amount_curve = _burst_fade
	fx.color_initial_ramp = _burst_colors
	parent.add_child(fx)
	fx.position = at
	fx.emitting = true
	parent.get_tree().create_timer(BURST_LIFE + 0.2).timeout.connect(fx.queue_free)
	return fx


static func _ensure_burst_look() -> void:
	if _burst_mesh != null:
		return
	_burst_mesh = BoxMesh.new()
	_burst_mesh.size = Vector3(0.028, 0.006, 0.018)
	_burst_mat = StandardMaterial3D.new()
	_burst_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_burst_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_burst_mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	_burst_mat.vertex_color_use_as_albedo = true
	_burst_mat.vertex_color_is_srgb = true
	_burst_mat.disable_fog = true
	_burst_colors = Gradient.new()
	_burst_colors.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CONSTANT
	_burst_colors.offsets = PackedFloat32Array([0.0, 0.17, 0.34, 0.5, 0.67, 0.84])
	_burst_colors.colors = PackedColorArray([
		Color(1.0, 0.22, 0.3), Color(1.0, 0.78, 0.2), Color(0.36, 1.0, 0.48),
		Color(0.25, 0.8, 1.0), Color(0.75, 0.4, 1.0), Color(1.0, 1.0, 1.0),
	])
	_burst_fade = Curve.new()
	_burst_fade.add_point(Vector2(0.0, 1.0))
	_burst_fade.add_point(Vector2(0.7, 1.0))
	_burst_fade.add_point(Vector2(1.0, 0.0))


## "+$250" popping off the screen and rising, the money printer's floater
## scaled up.
func _float_amount(win: int) -> void:
	win_pop(self, _screen_center + Vector3(-0.18, 0.12, 0.0), "+%s" % GameState.format_money(win),
		UITheme.MONEY)


## The floating amount ([code]WinPop[/code]): [param text] pops in at
## [param at] (local to [param parent]) in [param color], rises
## [param rise] metres and fades; frees itself.
static func win_pop(parent: Node3D, at: Vector3, text: String, color: Color,
		rise: float = 0.55, size: float = 1.0) -> Label3D:
	var label := Label3D.new()
	label.name = "WinPop"
	label.text = text
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.double_sided = true
	label.no_depth_test = true
	label.pixel_size = 0.0026 * size
	label.font_size = 64
	label.outline_size = 14
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.modulate = Color(color, 0.0)
	label.outline_modulate = Color(0.02, 0.06, 0.03, 0.0)
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	UITheme.apply_label3d(label, true)
	parent.add_child(label)
	label.position = at
	label.scale = Vector3.ONE * 0.4
	var tween := label.create_tween()
	tween.set_parallel(true)
	tween.tween_property(label, ^"position:y", at.y + rise, 1.4)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(label, ^"scale", Vector3.ONE * 1.15, 0.22)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(label, ^"modulate:a", 1.0, 0.08)
	tween.tween_property(label, ^"outline_modulate:a", 0.9, 0.08)
	tween.tween_property(label, ^"scale", Vector3.ONE * 0.9, 0.4)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN).set_delay(0.9)
	tween.tween_property(label, ^"modulate:a", 0.0, 0.35).set_delay(1.05)
	tween.tween_property(label, ^"outline_modulate:a", 0.0, 0.35).set_delay(1.05)
	tween.chain()
	tween.tween_callback(label.queue_free)
	return label


## The reel face drawn into the screen viewport: the bet picker between
## spins, the reels while they run, and the result with its sweep.
class SlotFace extends Control:
	enum Mode { BET, SPIN, RESULT }
	const CELL := Vector2(56, 32)
	const ORIGIN := Vector2(44, 22)
	const BG := Color.BLACK
	const GOLD := Color(1.0, 0.78, 0.25)
	const WIN_TONE := Color(0.36, 1.0, 0.48)
	const LOSE_TONE := Color(1.0, 0.26, 0.24)
	const LINE_COLORS := [Color(1, 0.3, 0.3), Color(1, 0.85, 0.2), Color(0.3, 0.9, 1),
		Color(0.5, 1, 0.4), Color(1, 0.45, 1)]
	## The result's sweep round the screen edge, and laps it runs in that time.
	const FX_SECONDS := 1.0
	const FX_LAPS := 1.25
	## How long the stopped reels stay up before the picker comes back.
	const RESULT_HOLD := 3.5
	const PRESS_SECONDS := 0.14
	## Bet picker keys (inside the reel frame) and the amount between them.
	const LESS_KEY := Rect2(54, 50, 30, 30)
	const MORE_KEY := Rect2(172, 50, 30, 30)
	const KEY_DEPTH := 3.0

	## The picker's stake (this peer's), and the stake of the spin on the reels.
	var stake := 10
	var spin_stake := 10
	var can_less := false
	var can_more := true
	var mode := Mode.BET
	var win := 0
	var mask := 0
	var blink := false
	var grid := PackedInt32Array()
	## 0..1 through the result sweep; below 0 it is not drawn.
	var fx := -1.0
	var _hold := 0.0
	var _press_dir := 0
	var _press_t := 0.0
	var _press_moved := true
	var _target := PackedInt32Array()
	var _strip := PackedInt32Array()
	var _scroll := [0.0, 0.0, 0.0]
	var _running := [false, false, false]

	func reset(start: PackedInt32Array) -> void:
		grid = start.duplicate()
		_target = start.duplicate()
		for i in 24:
			_strip.append(randi() % 6)

	func start(result: PackedInt32Array, amount: int, lines: int) -> void:
		_target = result.duplicate()
		win = amount
		mask = lines
		mode = Mode.SPIN
		fx = -1.0
		_running = [true, true, true]

	func stop_reel(col: int) -> void:
		_running[col] = false
		_scroll[col] = 0.0
		for row in 3:
			grid[row * 3 + col] = _target[row * 3 + col]

	func advance(delta: float) -> void:
		for col in 3:
			if _running[col]:
				_scroll[col] = fmod(float(_scroll[col]) + delta * 14.0, float(_strip.size()))

	func finish() -> void:
		for col in 3:
			stop_reel(col)
		mode = Mode.RESULT
		_hold = RESULT_HOLD
		fx = 0.0

	## Back to the picker (a stake step, or the result timing out).
	func show_bet() -> void:
		if mode == Mode.RESULT:
			mode = Mode.BET
			fx = -1.0

	## A picker key flash; [param moved] false flashes it red (at the limit).
	func press(dir: int, moved: bool) -> void:
		_press_dir = dir
		_press_t = PRESS_SECONDS
		_press_moved = moved
		show_bet()

	## Steps the timed bits. True while something on the face moves.
	func tick(delta: float) -> bool:
		var live := false
		if fx >= 0.0:
			fx += delta / FX_SECONDS
			if fx > 1.0:
				fx = -1.0
			live = true
		if _press_t > 0.0:
			_press_t = maxf(0.0, _press_t - delta)
			live = true
		if mode == Mode.RESULT:
			_hold -= delta
			if _hold <= 0.0:
				mode = Mode.BET
				live = true
		return live

	func _draw() -> void:
		var font := UITheme.font_title()
		draw_rect(Rect2(Vector2.ZERO, size), BG)
		var frame := Rect2(ORIGIN - Vector2(3, 3), CELL * Vector2(3, 3) + Vector2(6, 6))
		if mode == Mode.BET:
			_draw_picker(font)
		else:
			_draw_reels(font)
		# Mask the scroll overflow above and below the reels, then the header.
		draw_rect(Rect2(0, 0, size.x, ORIGIN.y - 3), BG)
		draw_rect(Rect2(0, ORIGIN.y + CELL.y * 3 + 3, size.x, size.y), BG)
		draw_string(font, Vector2(9, 14), "LUCKY 14", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, GOLD)
		var info := ""
		var info_color := Color(1, 0.95, 0.85)
		if mode == Mode.SPIN or (mode == Mode.RESULT and win <= 0):
			info = Loc.text("BET %s" % GameState.format_money(spin_stake))
		elif mode == Mode.RESULT:
			info = "+%s" % GameState.format_money(win)
			info_color = WIN_TONE
		if not info.is_empty():
			draw_string(font, Vector2(size.x - 9 - 110, 14), info, HORIZONTAL_ALIGNMENT_RIGHT, 110, 12,
				info_color)
		var frame_color := GOLD
		if mode == Mode.BET and blink:
			frame_color = GOLD.darkened(0.3)
		elif fx >= 0.0:
			# The reel frame lights up in the result's colour, then goes back to gold.
			frame_color = _tone().lerp(GOLD, smoothstep(0.5, 1.0, fx))
		draw_rect(frame, frame_color, false, 2.0)
		_draw_line_marks()
		if fx >= 0.0:
			_draw_sweep()

	func _draw_line_marks() -> void:
		var left_rows := [0, 1, 2, 0, 2]
		var right_rows := [0, 1, 2, 2, 0]
		for li in 5:
			var lit := mode == Mode.RESULT and (mask & (1 << li)) != 0
			var c: Color = LINE_COLORS[li]
			if not lit:
				c = c.darkened(0.6)
			var outer := 12.0 if li >= 3 else 0.0
			draw_circle(Vector2(ORIGIN.x - 14 - outer, ORIGIN.y + CELL.y * (0.5 + float(left_rows[li]))), 5.0, c)
			draw_circle(Vector2(ORIGIN.x + CELL.x * 3 + 12 + outer,
				ORIGIN.y + CELL.y * (0.5 + float(right_rows[li]))), 5.0, c)
		if mode == Mode.RESULT and mask != 0 and not blink:
			for li in 5:
				if (mask & (1 << li)) == 0:
					continue
				var pts: Array = LINES[li]
				var a := _cell_center(pts[0])
				var b := _cell_center(pts[2])
				draw_line(a - Vector2(14, 0), b + Vector2(14, 0), LINE_COLORS[li], 3.0)

	func _draw_reels(font: Font) -> void:
		for col in 3:
			var x := ORIGIN.x + col * CELL.x
			if col > 0:
				draw_line(Vector2(x - 1, ORIGIN.y), Vector2(x - 1, ORIGIN.y + CELL.y * 3),
					Color(1, 1, 1, 0.1), 1.0)
			if _running[col]:
				var off := fmod(float(_scroll[col]), 1.0)
				var base := int(_scroll[col])
				for row in range(-1, 3):
					var y := ORIGIN.y + (row + off) * CELL.y
					if y < ORIGIN.y - CELL.y * 0.5 or y > ORIGIN.y + CELL.y * 2.5:
						continue
					var sym := _strip[(base - row + _strip.size() * 4) % _strip.size()]
					_symbol(sym, Rect2(x, y, CELL.x - 2, CELL.y), font, 0.55)
			else:
				for row in 3:
					_symbol(grid[row * 3 + col], Rect2(x, ORIGIN.y + row * CELL.y, CELL.x - 2, CELL.y), font, 1.0)

	## BET over the stake, with a - key and a + key (the HUD keycap look).
	func _draw_picker(font: Font) -> void:
		var mid := ORIGIN.x + CELL.x * 1.5
		draw_string(font, Vector2(mid - 40, 42), Loc.text("BET"), HORIZONTAL_ALIGNMENT_CENTER, 80, 11,
			Color(1, 1, 1, 0.55))
		var amount := GameState.format_money(stake)
		var amount_size := 30 if amount.length() <= 4 else 24
		draw_string_outline(font, Vector2(mid - 44, 76), amount, HORIZONTAL_ALIGNMENT_CENTER, 88,
			amount_size, 2, GOLD.lightened(0.45))
		draw_string(font, Vector2(mid - 44, 76), amount, HORIZONTAL_ALIGNMENT_CENTER, 88,
			amount_size, GOLD)
		_draw_key(LESS_KEY, -1, can_less)
		_draw_key(MORE_KEY, 1, can_more)

	func _draw_key(r: Rect2, dir: int, enabled: bool) -> void:
		var down := _press_t > 0.0 and _press_dir == dir
		var cap := Rect2(r.position + Vector2(0, KEY_DEPTH if down else 0.0),
			r.size - Vector2(0, KEY_DEPTH))
		if not down:
			draw_rect(Rect2(r.position.x, r.end.y - KEY_DEPTH - 1, r.size.x, KEY_DEPTH + 1),
				Color(0.05, 0.05, 0.06))
		var fill := Color(0.17, 0.17, 0.19) if enabled else Color(0.09, 0.09, 0.1)
		var glyph := Color(1, 1, 1, 0.92) if enabled else Color(1, 1, 1, 0.22)
		if down:
			fill = fill.lightened(0.12)
			glyph = GOLD if _press_moved else LOSE_TONE
		draw_rect(cap, fill)
		draw_rect(Rect2(cap.position + Vector2(0.5, 0.5), cap.size - Vector2(1, 1)),
			Color(1, 1, 1, 0.28 if enabled else 0.1), false, 1.0)
		var c := cap.get_center()
		draw_rect(Rect2(c.x - 7, c.y - 1.5, 14, 3), glyph)
		if dir > 0:
			draw_rect(Rect2(c.x - 1.5, c.y - 7, 3, 14), glyph)

	## Green (win) or red (loss) light chasing round the screen edge, with
	## the HUD card's corner brackets, fading out over [constant FX_SECONDS].
	func _draw_sweep() -> void:
		var tone := _tone()
		var t := clampf(fx, 0.0, 1.0)
		var lap := (1.0 - pow(1.0 - t, 2.0)) * FX_LAPS
		var fade := 1.0 - smoothstep(0.7, 1.0, t)
		var inset := 2.0
		var w := size.x - inset * 2.0
		var h := size.y - inset * 2.0
		draw_set_transform(Vector2(inset, inset))
		HudPopup.paint_sweep(self, w, h, lap, tone, fade, 3.0)
		var close := lerpf(-8.0, 0.0, 1.0 - pow(1.0 - minf(t * 3.0, 1.0), 3.0))
		HudPopup.paint_brackets(self, w, h, close, Color(tone, 0.95 * fade), 18.0, 3.0)
		draw_set_transform(Vector2.ZERO)

	func _tone() -> Color:
		return WIN_TONE if win > 0 else LOSE_TONE

	func _cell_center(index: int) -> Vector2:
		@warning_ignore("integer_division")
		var row := index / 3
		var col := index % 3
		return ORIGIN + Vector2((col + 0.5) * CELL.x - 1, (row + 0.5) * CELL.y)

	## One reel symbol, each with a thin light rim so it reads on the black.
	func _symbol(sym: int, r: Rect2, font: Font, alpha: float) -> void:
		var c := r.get_center()
		var a := alpha
		match sym:
			0:
				var stem := Color(0.3, 0.75, 0.3, a)
				draw_line(c + Vector2(-5, 4), c + Vector2(2, -11), stem, 2.0)
				draw_line(c + Vector2(6, 4), c + Vector2(2, -11), stem, 2.0)
				for at: Vector2 in [c + Vector2(-6, 6), c + Vector2(7, 6)]:
					draw_circle(at, 6.0, Color(0.85, 0.08, 0.12, a))
					draw_arc(at, 6.0, 0.0, TAU, 20, _rim(Color(0.85, 0.08, 0.12), a), 1.0)
			1:
				var pts := PackedVector2Array()
				for i in 16:
					var ang := TAU * i / 16.0
					pts.append(c + Vector2(cos(ang) * 13.0, sin(ang) * 9.0))
				draw_colored_polygon(pts, Color(0.98, 0.86, 0.15, a))
				_outline(pts, _rim(Color(0.98, 0.86, 0.15), a))
			2:
				var bell := PackedVector2Array([c + Vector2(-4, -11), c + Vector2(4, -11),
					c + Vector2(11, 7), c + Vector2(-11, 7)])
				draw_colored_polygon(bell, Color(0.95, 0.7, 0.12, a))
				_outline(bell, _rim(Color(0.95, 0.7, 0.12), a))
				draw_circle(c + Vector2(0, 9), 3.0, Color(0.7, 0.45, 0.05, a))
				draw_arc(c + Vector2(0, 9), 3.0, 0.0, TAU, 12, _rim(Color(0.95, 0.7, 0.12), a), 1.0)
			3:
				var bar := Rect2(c - Vector2(17, 8), Vector2(34, 16))
				draw_rect(bar, Color(0.16, 0.18, 0.24, a))
				draw_rect(Rect2(bar.position + Vector2(0.5, 0.5), bar.size - Vector2(1, 1)),
					Color(0.85, 0.88, 0.95, 0.85 * a), false, 1.0)
				draw_string(font, c + Vector2(-17, 5), "BAR", HORIZONTAL_ALIGNMENT_CENTER, 34, 11,
					Color(1, 1, 1, a))
			4:
				draw_string_outline(font, c + Vector2(-12, 10), "7", HORIZONTAL_ALIGNMENT_CENTER, 24, 26,
					2, _rim(Color(0.9, 0.08, 0.1), a))
				draw_string(font, c + Vector2(-12, 10), "7", HORIZONTAL_ALIGNMENT_CENTER, 24, 26,
					Color(0.9, 0.08, 0.1, a))
			_:
				var gem := PackedVector2Array([c + Vector2(0, -12), c + Vector2(11, -2),
					c + Vector2(0, 12), c + Vector2(-11, -2)])
				draw_colored_polygon(gem, Color(0.3, 0.85, 1.0, a))
				draw_line(c + Vector2(-11, -2), c + Vector2(11, -2), Color(0.7, 0.95, 1.0, 0.6 * a), 1.0)
				_outline(gem, _rim(Color(0.3, 0.85, 1.0), a))

	## The thin rim colour for a symbol of [param fill].
	func _rim(fill: Color, a: float) -> Color:
		return Color(fill.lightened(0.6), 0.9 * a)

	func _outline(pts: PackedVector2Array, color: Color) -> void:
		var closed := pts.duplicate()
		closed.append(pts[0])
		draw_polyline(closed, color, 1.0)
