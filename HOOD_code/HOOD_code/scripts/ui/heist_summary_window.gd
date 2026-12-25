class_name HeistSummaryWindow
extends JuicyWindow

## HEIST COMPLETE: fades into a cinematic of the crew lined up in a crescent
## in the Kastel HQ parking (the `heist_lineup` socket), every one turned to
## the same point in front of the line. The camera starts low and far and
## glides in, easing to a stop. Only then does the card unfold over almost the
## whole screen (with the HUD card's light sweep and sheen) and fill in: the
## take, money bags / respect / clock tiles, the stolen goods and the crew,
## then the score ring fills and the grade letter pops.
##
## Territory missions ([MissionRunner]) play it too, at their end either way:
## the recap's `header` (MISSION COMPLETE / MISSION FAILED, red when
## `failed`) replaces HEIST COMPLETE, and `stat_label` / `stat_value` replace
## the MONEY BAGS tile.
##
## Plays on every peer from [signal Heists.heist_completed]. The line-up is
## local stand-ins built from each player's look; the real bodies stay where
## they are. [Heists] moves the whole crew into Kastel HQ while the screen is
## black at the end, so nothing here is networked.
##
## Crewmates who were dead or downed at the finish stand in the line idle;
## [constant BLAST_AT] into the shot a grenade blast goes off at each one's
## feet in line order, [constant BLAST_GAP] apart, and throws their stand-in
## into a ragdoll. Only for show: the boom and the flop are local to the
## stage, nothing is hurt and no real prop is touched. Every peer runs the same
## timeline from the same [signal Heists.heist_completed].

const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
const FADE_IN := 0.45
const REVEAL := 0.8
## Fade back to black this long before the end, so the server's move to HQ
## lands on a black screen.
const FADE_OUT_AT := 1.45
const FADE_OUT := 0.5
const RETURN_FADE := 0.6

const LINE_RADIUS := 6.0
const ACTOR_SPACING := 1.35
const CAM_HEIGHT_FROM := 0.35
const CAM_HEIGHT_TO := 0.75
const LOOK_HEIGHT := 0.95
const DOLLY_SECONDS := 6.0
## Metres around the line-up cleared of cars, people and loose loot.
const CLEAR_RADIUS := 14.0
## Seconds into the shot (after the fade in) the first crewmate who went down
## is blown off their feet; the next ones follow BLAST_GAP apart.
const BLAST_AT := 2.0
const BLAST_GAP := 0.2
## The blast's look, size and shove come from this item.
const BLAST_ITEM := &"grenade"
## Metres in front of the toes the blast goes off, so the body flies back.
const BLAST_FRONT := 0.4
## Share of a point-blank grenade shove the stand-in takes: the full one
## throws a body about 8 m, out of the shot; this lands it a few metres back.
const BLAST_SHOVE := 0.6

## The card opens this long after the camera stops, and takes CARD_OPEN to
## unfold before its blocks start fading in, ROW_GAP apart.
const CARD_DELAY := 0.25
const CARD_OPEN := 0.5
const ROW_GAP := 0.32
const COUNT_SECONDS := 1.3
const SCORE_FILL := 1.4
const MAX_LIST_ROWS := 5
const LETTERBOX := 54.0

const GOLD := Color(1.0, 0.82, 0.32)
## Idle poses for crewmates who made it, dealt out without repeats while
## there are enough.
const ALIVE_POSES: Array[StringName] = [&"smoke", &"crouch_gun", &"hands_up", &"guard_gun"]

var _recap: Dictionary = {}
var _t := 0.0
var _duration := 13.0
var _built := false
var _closing := false
var _hud_was_visible := true

var _stage: Node3D
var _camera: Camera3D
## Bodies hidden near the line-up for the shot (see [method _hide_crowd]).
var _hidden: Array[Node3D] = []
var _cam_from := Vector3.ZERO
var _cam_to := Vector3.ZERO
var _look := Vector3.ZERO
## Stand-ins of crewmates who went down, in line order, waiting on their blast.
var _doomed: Array[CharacterVisual] = []
var _blasts_fired := 0
## Shot time (s after the fade in) of each blast so far, in order (smoke).
var blast_times: Array[float] = []

var _fade: ColorRect
var _card: SummaryFrame
var _header: Label
var _title: Label
var _left: VBoxContainer
var _cash_label: Label
var _ring: ScoreRing
var _grade: Label
var _score_label: Label
## Blocks on the card in the order they fade in.
var _reveal: Array[Control] = []
var _shown_rows := 0
var _cash_counting := false
var _score_started := false
var _grade_popped := false
var _pop_dummy: Control


func _on_ready_configured() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_overlay()
	set_process(false)


## Every peer: start the summary for [param recap] (see [method Heists._complete]).
func play(recap: Dictionary) -> void:
	if WorldRuntime.current == null:
		return
	_recap = recap.duplicate(true)
	_duration = maxf(float(recap.get("seconds", Heists.SUMMARY_SECONDS)), 6.0)
	if is_open:
		_teardown_stage()
	_reset_timeline()
	if not is_open:
		UIManager.open(window_id)


func _reset_timeline() -> void:
	_t = 0.0
	_built = false
	_closing = false
	_shown_rows = 0
	_cash_counting = false
	_score_started = false
	_grade_popped = false
	_blasts_fired = 0
	blast_times.clear()
	_set_fade(0.0)
	_card.visible = false
	_fill_card()


func _on_before_open() -> void:
	var hud := UIManager.hud_node()
	_hud_was_visible = hud == null or hud.visible
	_set_grade(true)
	set_process(true)


func _on_before_close() -> void:
	set_process(false)
	_set_grade(false)
	_teardown_stage()
	var hud := UIManager.hud_node()
	if hud != null:
		hud.visible = _hud_was_visible
	_give_back_camera()


func _pop_target() -> Control:
	return _pop_dummy


## No low-health grey over the shot (see [method Boot.set_cinematic_grade]).
func _set_grade(on: bool) -> void:
	var boot := get_tree().current_scene
	if boot != null and boot.has_method(&"set_cinematic_grade"):
		boot.call(&"set_cinematic_grade", on)


# --------------------------------------------------------------------------
# Timeline
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	_t += delta
	if not _built:
		_set_fade(clampf(_t / FADE_IN, 0.0, 1.0))
		if _t >= FADE_IN:
			_build_stage()
		return
	var since := _t - FADE_IN
	if since < REVEAL:
		_set_fade(1.0 - since / REVEAL)
	# A respawn or a window elsewhere can grab the view; this shot owns it.
	if _camera != null and is_instance_valid(_camera) and not _camera.current:
		_camera.make_current()
	_move_camera(clampf(since / DOLLY_SECONDS, 0.0, 1.0))
	_tick_blasts(since)
	_tick_card()
	var out_at := _duration - FADE_OUT_AT
	if _t >= out_at and _t < _duration:
		_set_fade(clampf((_t - out_at) / FADE_OUT, 0.0, 1.0))
	if _t >= _duration and not _closing:
		_closing = true
		_finish()


## Black: drop the stage, hand the view back, then fade into gameplay.
func _finish() -> void:
	_set_fade(1.0)
	_card.visible = false
	_teardown_stage()
	_give_back_camera()
	var hud := UIManager.hud_node()
	if hud != null:
		hud.visible = _hud_was_visible
	var tween := create_tween()
	tween.tween_method(_set_fade, 1.0, 0.0, RETURN_FADE)
	tween.tween_callback(close)


func _set_fade(alpha: float) -> void:
	if _fade == null:
		return
	_fade.color.a = alpha
	_fade.visible = alpha > 0.001


func _give_back_camera() -> void:
	if _camera != null and is_instance_valid(_camera):
		_camera.clear_current(false)
	var player := UIManager.local_player as Player
	if player != null and player.camera != null and player.camera.is_inside_tree():
		player.camera.make_current()


# --------------------------------------------------------------------------
# Stage: the crew line-up and the camera
# --------------------------------------------------------------------------

func _build_stage() -> void:
	_built = true
	_set_fade(1.0)
	var hud := UIManager.hud_node()
	if hud != null:
		hud.visible = false
	_stage = Node3D.new()
	_stage.name = "HeistSummaryStage"
	WorldRuntime.current.local_fx.add_child(_stage)
	var anchor := _lineup_anchor()
	var crew: Array = _recap.get("crew", [])
	if crew.is_empty():
		var me := UIManager.local_player as Player
		crew = [{"peer": me.peer_id if me != null else 1, "name": "", "down": false}]
	var forward := -anchor.basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 0.001 else Vector3.FORWARD
	# The line bows away from the camera: everyone stands on a circle around
	# one point out in front and turns to face it.
	var focus := anchor.origin + forward * LINE_RADIUS
	var total := ACTOR_SPACING * crew.size()
	var poses := ALIVE_POSES.duplicate()
	poses.shuffle()
	_doomed.clear()
	var spots: Array[Vector3] = []
	var along := -total * 0.5
	for i in crew.size():
		var angle := (along + ACTOR_SPACING * 0.5) / LINE_RADIUS
		along += ACTOR_SPACING
		var out := (-forward).rotated(Vector3.UP, angle)
		var at := _ground(focus + out * LINE_RADIUS)
		spots.append(at)
		var row: Dictionary = crew[i]
		var face := (focus - at)
		var yaw := atan2(-face.x, -face.z)
		if bool(row.get("down", false)):
			# Stands idle until its blast (see _tick_blasts).
			_doomed.append(_make_actor(row, at, yaw, &"idle", "Down_%d"))
		else:
			var pose: StringName = poses[i % poses.size()]
			_make_actor(row, at, yaw, pose)
	var box := AABB(spots[0], Vector3.ZERO)
	for at: Vector3 in spots:
		box = box.expand(at)
	var center := box.get_center()
	_hide_crowd(center, CLEAR_RADIUS)
	_look = center + Vector3.UP * LOOK_HEIGHT
	var width := maxf(box.size.x, box.size.z) + 1.2
	var near := maxf(3.8, width * 0.95 + 1.8)
	_cam_from = center + forward * (near + 7.0) + Vector3.UP * CAM_HEIGHT_FROM
	_cam_to = center + forward * near + Vector3.UP * CAM_HEIGHT_TO
	_camera = Camera3D.new()
	_camera.name = "HeistSummaryCamera"
	_camera.fov = 52.0
	_camera.far = 400.0
	_camera.cull_mask = BuildingInterior.without_fp(_camera.cull_mask)
	_stage.add_child(_camera)
	_move_camera(0.0)
	_camera.make_current()
	Sfx.play_ui(&"destroy" if bool(_recap.get("failed", false)) else &"mission_completed", -4.0)


func _teardown_stage() -> void:
	if _camera != null and is_instance_valid(_camera):
		_camera.clear_current(false)
	_camera = null
	# Blasts still to come die with the stage (skipped or cut short).
	_doomed.clear()
	if _stage != null and is_instance_valid(_stage):
		_stage.queue_free()
	_stage = null
	for node: Node3D in _hidden:
		if is_instance_valid(node):
			# Not a plain visible = true: a van that rolled on while hidden drew
			# its doors back where it was hidden once they swung.
			PhysicsUtil.show_again(node)
	_hidden.clear()


## This screen only: the van parked at the dropoff, passers-by and the crew's
## real bodies would stand in the shot. They come back with the teardown.
## The crew's ride home the server parked behind the line (recap `parked`,
## [method Heists.park_ride_home]) stays in the shot; the real bodies are
## hidden wherever they are (a driver just put out of it stands beside it).
func _hide_crowd(center: Vector3, radius: float) -> void:
	_hidden.clear()
	var parked: Array = _recap.get("parked", [])
	for group: StringName in [&"player", Npc.GROUP, Vehicle.GROUP, ItemPickup.GROUP, PingMarker.GROUP]:
		for node: Node in get_tree().get_nodes_in_group(group):
			var body := node as Node3D
			if body == null or not body.visible:
				continue
			if group == Vehicle.GROUP and parked.has(String(body.get_path())):
				continue
			if group != &"player" and body.global_position.distance_to(center) > radius:
				continue
			body.visible = false
			_hidden.append(body)


## Ease-out dolly toward the crew, low to the ground, framing them centred.
func _move_camera(k: float) -> void:
	if _camera == null or not _camera.is_inside_tree():
		return
	var e := 1.0 - pow(1.0 - k, 3.0)
	_camera.global_position = _cam_from.lerp(_cam_to, e)
	_camera.look_at(_look, Vector3.UP)


func _lineup_anchor() -> Transform3D:
	return CribParking.lineup_anchor(get_tree())


## Floor under [param at] (world and placed props), or [param at] itself.
func _ground(at: Vector3) -> Vector3:
	var space := WorldRuntime.current.get_world_3d().direct_space_state
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
		at + Vector3.UP * 2.5, at + Vector3.DOWN * 6.0, 1 | 16))
	return hit["position"] if not hit.is_empty() else at


## A stand-in dressed like the crewmate's own body.
func _make_visual(row: Dictionary, parent: Node3D) -> CharacterVisual:
	var player := NetUtil.player_for_peer(int(row.get("peer", 0)))
	var visual := CharacterVisual.new()
	visual.name = "Actor"
	visual.set_model_path(player.body_model_path() if player != null \
		else CharacterVisual.MODEL_SCENE.resource_path)
	parent.add_child(visual)
	if player != null:
		player.style_visual(visual)
		visual.set_worn_pieces(ClothingCatalog.worn_pieces(player.equipped_worn))
	return visual


func _make_actor(row: Dictionary, at: Vector3, yaw: float, pose: StringName,
		root_name: String = "Crew_%d") -> CharacterVisual:
	var root := Node3D.new()
	root.name = root_name % int(row.get("peer", 0))
	_stage.add_child(root)
	root.global_position = at
	root.rotation.y = yaw
	var visual := _make_visual(row, root)
	match pose:
		&"smoke":
			visual.set_locomotion(0.0)
			visual.set_smoking(true)
		&"crouch_gun":
			visual.set_held_item(&"pistol")
			visual.set_weapon_overlay(true)
			visual.set_locomotion(0.0, true)
		&"hands_up":
			visual.play_body_loop(&"hands_up")
		&"guard_gun":
			visual.set_held_item(&"shotgun")
			visual.set_weapon_overlay(true, true)
			visual.set_locomotion(0.0)
		_:
			visual.set_locomotion(0.0)
	return visual


## Fires every blast whose time has come, in line order.
func _tick_blasts(since: float) -> void:
	while _blasts_fired < _doomed.size() and since >= BLAST_AT + BLAST_GAP * _blasts_fired:
		_blast(_doomed[_blasts_fired])
		_blasts_fired += 1
		blast_times.append(since)


## A grenade's boom just in front of [param visual]'s toes and the grenade's
## shove for a body there ([constant BLAST_SHOVE] of it), into a ragdoll.
## Local and harmless: no
## [method ExplosionFx.apply_area], so no damage, heat or stats.
func _blast(visual: CharacterVisual) -> void:
	if not is_instance_valid(visual) or _stage == null or not is_instance_valid(_stage):
		return
	var item := ItemDB.get_item(BLAST_ITEM) if ItemDB != null else null
	var radius := item.blast_radius if item != null and item.blast_radius > 0.2 else 4.5
	var knockback := item.knockback if item != null and item.knockback > 0.0 else 16.0
	var root := visual.get_parent() as Node3D
	var feet := root.global_position
	var front := -root.global_basis.z
	front.y = 0.0
	var at := feet + front.normalized() * BLAST_FRONT
	# Under the stage, so a skip or the teardown takes the smoke with it.
	ExplosionFx.play(_stage, at, radius)
	# Bone layer 0: nothing real ever finds these bones.
	visual.start_ragdoll(RID(), 0)
	_spare_real_bodies(visual, feet)
	visual.apply_ragdoll_impulse(
		ExplosionFx.ragdoll_impulse(feet, at, radius, knockback) * BLAST_SHOVE, at)


## The flop must not shove anything real: loose world props and other
## ragdolls near the line-up are made exceptions for [param visual]'s bones.
## Static floors and walls still hold it up.
func _spare_real_bodies(visual: CharacterVisual, at: Vector3) -> void:
	var shape := SphereShape3D.new()
	shape.radius = CLEAR_RADIUS
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = shape
	params.transform = Transform3D(Basis.IDENTITY, at)
	# Placed props and world clutter (16) and other ragdolls; the static level (1)
	# only ever holds bones up.
	params.collision_mask = WorldProp.BODY_LAYER | CharacterVisual.RAGDOLL_SELF_LAYER
	params.collide_with_bodies = true
	params.collide_with_areas = false
	for hit: Dictionary in _stage.get_world_3d().direct_space_state.intersect_shape(params, 256):
		var body := hit.get("collider") as PhysicsBody3D
		if body == null or body is StaticBody3D or _stage.is_ancestor_of(body):
			continue
		visual.add_ragdoll_exception(body.get_rid())


# --------------------------------------------------------------------------
# The card
# --------------------------------------------------------------------------

func _build_overlay() -> void:
	for top: bool in [true, false]:
		var bar := ColorRect.new()
		bar.color = Color.BLACK
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.anchor_right = 1.0
		bar.anchor_top = 0.0 if top else 1.0
		bar.anchor_bottom = 0.0 if top else 1.0
		bar.offset_top = 0.0 if top else -LETTERBOX
		bar.offset_bottom = LETTERBOX if top else 0.0
		add_child(bar)
	# Almost the whole screen, inside the letterbox.
	_card = SummaryFrame.new()
	_card.name = "Card"
	_card.tone = GOLD
	_card.anchor_left = 0.06
	_card.anchor_right = 0.94
	_card.anchor_top = 0.0
	_card.anchor_bottom = 1.0
	_card.offset_top = LETTERBOX + 18.0
	_card.offset_bottom = -LETTERBOX - 18.0
	add_child(_card)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side: String in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 44)
	for side: String in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 32)
	_card.add_child(margin)
	var page := VBoxContainer.new()
	page.add_theme_constant_override("separation", 16)
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(page)
	# Header: what was pulled off.
	_header = _label("HEIST COMPLETE", 18, GOLD)
	page.add_child(_header)
	_title = _label("", 40, UITheme.TEXT)
	page.add_child(_title)
	page.add_child(_rule(Vector2(0, 1)))
	# Body: the numbers on the left, the score on the right.
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 40)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	page.add_child(body)
	_left = VBoxContainer.new()
	_left.add_theme_constant_override("separation", 22)
	_left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_left.size_flags_stretch_ratio = 1.7
	_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(_left)
	body.add_child(_rule(Vector2(1, 0)))
	var right := VBoxContainer.new()
	right.alignment = BoxContainer.ALIGNMENT_CENTER
	right.add_theme_constant_override("separation", 10)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(right)
	var score_key := _label("SCORE", 14, UITheme.TEXT_MUTED)
	score_key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	right.add_child(score_key)
	_ring = ScoreRing.new()
	_ring.custom_minimum_size = Vector2(230, 230)
	_ring.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_ring.color = GOLD
	right.add_child(_ring)
	_grade = _label("", 120, GOLD)
	_grade.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_grade.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_grade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_grade.add_theme_color_override("font_outline_color", Color.BLACK)
	_grade.add_theme_constant_override("outline_size", 10)
	_ring.add_child(_grade)
	_score_label = _label("", 30, UITheme.TEXT)
	_score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	right.add_child(_score_label)
	_fade = ColorRect.new()
	_fade.name = "Fade"
	_fade.color = Color(0, 0, 0, 0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_fade)
	_pop_dummy = Control.new()
	_pop_dummy.visible = false
	add_child(_pop_dummy)


func _label(text: String, size: int, color: Color) -> Label:
	var label := UITheme.make_label(text, size, color)
	label.add_theme_font_override("font", UITheme.font_title())
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


## A thin gold rule: [param size] (0, 1) runs across, (1, 0) runs down.
func _rule(size: Vector2) -> ColorRect:
	var rule := ColorRect.new()
	rule.color = Color(GOLD, 0.3)
	rule.custom_minimum_size = size
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rule


## Fills the left side for this recap: the take, three stat tiles, then the
## stolen goods and the crew side by side. Each block fades in on its turn.
func _fill_card() -> void:
	_title.text = String(_recap.get("name", "Heist")).to_upper()
	_header.text = String(_recap.get("header", "HEIST COMPLETE"))
	_header.add_theme_color_override("font_color",
		UITheme.ERROR if bool(_recap.get("failed", false)) else GOLD)
	for child: Node in _left.get_children():
		child.queue_free()
	_reveal.clear()
	var take := VBoxContainer.new()
	take.add_theme_constant_override("separation", 0)
	take.mouse_filter = Control.MOUSE_FILTER_IGNORE
	take.add_child(_label("TAKE HOME", 14, UITheme.TEXT_MUTED))
	_cash_label = _label(GameState.format_money(0), 60, UITheme.GOOD)
	take.add_child(_cash_label)
	_left.add_child(take)
	_reveal.append(take)
	var tiles := HBoxContainer.new()
	tiles.add_theme_constant_override("separation", 14)
	tiles.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_left.add_child(tiles)
	_reveal.append(_tile(tiles, String(_recap.get("stat_label", "MONEY BAGS")),
		String(_recap.get("stat_value", "%d / %d" % [int(_recap.get("bags", 0)), int(_recap.get("bags_total", 0))])),
		UITheme.ERROR if bool(_recap.get("failed", false)) else UITheme.TEXT))
	var respect := int(_recap.get("respect", 0))
	_reveal.append(_tile(tiles, "RESPECT", "+%d" % respect if respect > 0 else "-",
		GOLD if respect > 0 else UITheme.TEXT))
	if bool(_recap.get("timed_out", false)):
		_reveal.append(_tile(tiles, "CLOCK", "BLOWN", UITheme.ERROR))
	else:
		# The red timer as it stood at the finish ("04:30"), not a share of it.
		_reveal.append(_tile(tiles, "CLOCK LEFT",
			Heists.clock_text(float(_recap.get("hours_left", 0.0))), UITheme.TEXT))
	var lists := HBoxContainer.new()
	lists.add_theme_constant_override("separation", 36)
	lists.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lists.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_left.add_child(lists)
	_reveal.append(_goods_list(lists))
	_reveal.append(_crew_list(lists))
	for node: Control in _reveal:
		node.modulate.a = 0.0
	_ring.ratio = 0.0
	_ring.queue_redraw()
	_grade.text = String(_recap.get("grade", "D"))
	_grade.modulate.a = 0.0
	_score_label.text = ""


func _tile(row: HBoxContainer, key: String, value: String, color: Color) -> Control:
	var tile := PanelContainer.new()
	tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tile.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tile.add_theme_stylebox_override("panel",
		UITheme.flat(Color(1, 1, 1, 0.04), Color(1, 1, 1, 0.12), 1, 14, 2))
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_label(key, 13, UITheme.TEXT_MUTED))
	box.add_child(_label(value, 28, color))
	tile.add_child(box)
	row.add_child(tile)
	return tile


## Stolen goods as icon rows (cash is the take above). Long lists end in a
## "+N more" line so the card never overflows.
func _goods_list(parent: HBoxContainer) -> Control:
	var list := _list_column(parent, "STOLEN GOODS")
	var rows: Array = []
	for entry: Variant in _recap.get("items", []):
		if typeof(entry) == TYPE_DICTIONARY \
				and StringName(String((entry as Dictionary).get("id", ""))) != GameState.CASH_ID:
			rows.append(entry)
	if rows.is_empty():
		list.add_child(_label("Nothing but cash", 18, UITheme.TEXT_DIM))
	for i in mini(rows.size(), MAX_LIST_ROWS):
		var id := StringName(String((rows[i] as Dictionary).get("id", "")))
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 10)
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var icon := TextureRect.new()
		icon.texture = ItemDB.icon(id)
		icon.custom_minimum_size = Vector2(28, 28)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.add_child(icon)
		var item_name := _label(ItemDB.display_name(id), 18, UITheme.TEXT)
		item_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		item_name.clip_text = true
		line.add_child(item_name)
		line.add_child(_label("x%d" % int((rows[i] as Dictionary).get("count", 0)), 18, GOLD))
		list.add_child(line)
	if rows.size() > MAX_LIST_ROWS:
		list.add_child(_label("+%d more" % (rows.size() - MAX_LIST_ROWS), 15, UITheme.TEXT_MUTED))
	return list


## The crew: who made it home and who went down.
func _crew_list(parent: HBoxContainer) -> Control:
	var list := _list_column(parent, "CREW")
	var crew: Array = _recap.get("crew", [])
	for i in mini(crew.size(), MAX_LIST_ROWS):
		if typeof(crew[i]) != TYPE_DICTIONARY:
			continue
		var row: Dictionary = crew[i]
		var down := bool(row.get("down", false))
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 10)
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var who := _label(String(row.get("name", "?")), 18, UITheme.TEXT_DIM if down else UITheme.TEXT)
		who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		who.clip_text = true
		line.add_child(who)
		line.add_child(_label("DOWN" if down else "MADE IT", 15, UITheme.ERROR if down else UITheme.GOOD))
		list.add_child(line)
	if crew.size() > MAX_LIST_ROWS:
		list.add_child(_label("+%d more" % (crew.size() - MAX_LIST_ROWS), 15, UITheme.TEXT_MUTED))
	return list


func _list_column(parent: HBoxContainer, title: String) -> VBoxContainer:
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 8)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	list.add_child(_label(title, 14, UITheme.TEXT_MUTED))
	parent.add_child(list)
	return list


## After the camera has stopped: the card unfolds from its middle line with a
## sheen crossing it, then each block fades in, the take counts up, the ring
## fills and the grade pops.
func _tick_card() -> void:
	var card_at := FADE_IN + DOLLY_SECONDS + CARD_DELAY
	if _t < card_at:
		return
	if not _card.visible:
		_open_card()
	var since := _t - card_at - CARD_OPEN
	if since < 0.0:
		return
	var due := int(since / ROW_GAP) + 1
	while _shown_rows < mini(due, _reveal.size()):
		var node := _reveal[_shown_rows]
		_shown_rows += 1
		node.pivot_offset = node.size * 0.5
		node.scale = Vector2.ONE * 0.94
		var tween := create_tween().set_parallel(true)
		tween.tween_property(node, "modulate:a", 1.0, 0.3)
		tween.tween_property(node, "scale", Vector2.ONE, 0.35) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		Sfx.play_ui(&"ui_click", -14.0, 1.0 + _shown_rows * 0.04)
		if _shown_rows == 1 and not _cash_counting:
			_cash_counting = true
			var count := create_tween()
			count.tween_method(_show_cash, 0.0, float(_recap.get("cash", 0)), COUNT_SECONDS) \
				.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	var score_at := ROW_GAP * _reveal.size() + 0.3
	if since >= score_at and not _score_started:
		_score_started = true
		var fill := create_tween()
		fill.tween_method(_show_score, 0.0, float(int(_recap.get("score", 0))), SCORE_FILL) \
			.set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	if since >= score_at + SCORE_FILL and not _grade_popped:
		_grade_popped = true
		_grade.pivot_offset = _ring.size * 0.5
		_grade.scale = Vector2.ONE * 0.2
		_grade.modulate.a = 1.0
		var pop := create_tween()
		pop.tween_property(_grade, "scale", Vector2.ONE, 0.5) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		Juicy.punch(_ring, 1.08, 0.35)
		Sfx.play_ui(&"money", -4.0, 1.15)


func _open_card() -> void:
	_card.visible = true
	_card.pivot_offset = _card.size * 0.5
	_card.scale = Vector2(0.96, 0.02)
	_card.modulate.a = 0.0
	_card.sheen = 0.0
	_card.bracket = 30.0
	var tween := create_tween().set_parallel(true)
	tween.tween_property(_card, "modulate:a", 1.0, 0.2)
	tween.tween_property(_card, "scale", Vector2.ONE, CARD_OPEN) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(_card, "bracket", 4.0, CARD_OPEN + 0.15) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(_card, "sheen", 1.0, 1.1).set_delay(0.15)
	Sfx.play_ui(&"ui_open", -6.0, 0.9)


func _show_cash(value: float) -> void:
	if _cash_label != null:
		_cash_label.text = GameState.format_money(roundi(value))


func _show_score(value: float) -> void:
	_ring.ratio = value / 100.0
	_ring.queue_redraw()
	_score_label.text = "%d / 100" % roundi(value)


## The card face: the same black face, light sweep round the outline, sheen
## and corner brackets as the HUD's OBJECTIVE / JOB COMPLETE card
## ([HudPopup]), at full-screen size.
class SummaryFrame:
	extends Control

	var tone := Color.WHITE
	var sweep := 0.0
	## 0..1 while the sheen crosses; -1 hides it.
	var sheen := -1.0:
		set(value):
			sheen = value
			queue_redraw()
	var bracket := 4.0:
		set(value):
			bracket = value
			queue_redraw()

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		visible = false

	func _process(delta: float) -> void:
		if not is_visible_in_tree():
			return
		sweep = fmod(sweep + delta * HudPopup.SWEEP_SPEED * 0.6, 1.0)
		queue_redraw()

	func _draw() -> void:
		var w := size.x
		var h := size.y
		if w <= 0.0 or h <= 0.0:
			return
		HudPopup.paint_card(self, w, h)
		HudPopup.paint_sheen(self, w, h, sheen)
		HudPopup.paint_sweep(self, w, h, sweep, tone)
		HudPopup.paint_brackets(self, w, h, bracket, tone)


## The circular score bar.
class ScoreRing:
	extends Control

	var ratio := 0.0
	var color := Color.WHITE

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.5 - 10.0
		draw_circle(c, r + 7.0, Color(0.0, 0.0, 0.0, 0.55))
		draw_arc(c, r, 0.0, TAU, 72, Color(color, 0.18), 12.0, true)
		var arc := TAU * clampf(ratio, 0.0, 1.0)
		if arc > 0.01:
			draw_arc(c, r, -PI * 0.5, -PI * 0.5 + arc, 72, color, 12.0, true)
