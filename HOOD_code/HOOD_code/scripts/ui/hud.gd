extends Control

## Always-on gameplay overlay: crosshair, interaction prompt, quick slots,
## survival bars, bottom-left chat, quest tracker and the bottom-right
## [InputHints] box. Time and money live on the phone.

const POLICE_GROUP := &"police"
const CHASE_GROUP := &"police_chase"
const WANTED_RED := Color(0.92, 0.18, 0.15)
## WANTED label colour (the scene's, red: the police shoot), UNDER ARREST's
## (yellow: they come to cuff) and INVESTIGATING's (blue: they only search)
## ([method PoliceChaseDirector.wanted_status]).
const WANTED_TEXT := Color(0.86, 0.16, 0.14)
const ARREST_TEXT := Color(1.0, 0.82, 0.16)
const INVESTIGATING_TEXT := Color(0.35, 0.62, 1.0)
## The cuff meter ([method PoliceChaseDirector.cuff_progress]): its width and
## where it hangs (px under the screen centre).
const CUFF_W := 240.0
const CUFF_Y := 84.0
## Largest label size; a longer word steps down until it fits the meter.
const WANTED_FONT := 20
const STRIPE_SHADER := preload("res://shaders/ui_stripes_panel.gdshader")
const WARP_SHADER := preload("res://shaders/hud_warp.gdshader")
const HIT_MARKER_WHITE := Color(0.949, 0.957, 0.976, 1.0)
const HIT_MARKER_KILL := Color(0.92, 0.14, 0.12, 1.0)
## Top-centre stack under the compass (which ends at y 40).
const TOP_STACK_Y := 46.0
const TOP_STACK_GAP := 6.0
const HEIST_TIMER_H := 48.0
const WANTED_H := 36.0
## Room over the WANTED meter: its corner brackets close in from
## [constant Juicy.HoverBrackets.FROM] px out, and the HUD tilt drops the
## heist timer's outer corners a few px, so WANTED keeps clear of the timer
## card even as it pops in.
const WANTED_PAD := 10.0
## px/s the objective card slides down when WANTED (or the timer) comes up
## over it mid-play.
const BANNER_MAKE_ROOM_SPEED := 900.0
## The objective card's slot when nothing else is up.
const BANNER_TOP := 64.0
## Lock game windows ([method lock_game_open]).
const LOCK_GAMES: Array[StringName] = [&"lockpick", &"atm_breach", &"car_lockpick", &"defuse"]
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
## Key prompts re-read their details (item names, "Water 80%") this often;
## a mode change (car, carry, wiring, build) or a hands / focus signal
## rebuilds them at once.
const HINTS_SECONDS := 0.1
## Vitals icons throb at or under these: health share of max, hunger points
## (where the hunger bar turns red).
const LOW_HEALTH_SHARE := 0.3
const LOW_HUNGER := 20.0

## How far each corner widget turns toward the middle of the screen, in
## degrees (0 = flat). See `shaders/hud_warp.gdshaderinc`.
@export_range(0.0, 8.0, 0.1) var hud_tilt_degrees := 2.2:
	set(value):
		hud_tilt_degrees = value
		_sync_warp()
## How much shorter a widget's inner end gets (light perspective, 0 = none).
@export_range(0.0, 0.3, 0.005) var hud_squeeze := 0.06:
	set(value):
		hud_squeeze = value
		_sync_warp()

@onready var crosshair: Control = $Crosshair
@onready var crosshair_dot: ColorRect = get_node_or_null("Crosshair/Dot") as ColorRect
@onready var hit_marker: Control = get_node_or_null("Crosshair/HitMarker") as Control
@onready var left_dock: Control = $LeftDock
@onready var prompt: WorldPrompt = $InteractPrompt
@onready var hold_bar: ProgressBar = $HoldBar
@onready var hotbar: HBoxContainer = $LeftDock/Hotbar
@onready var tier_label: Label = $TopLeft/Tier
@onready var health_bar: ProgressBar = get_node_or_null("LeftDock/Needs/HealthRow/Health") as ProgressBar
@onready var hunger_bar: ProgressBar = $LeftDock/Needs/HungerRow/Hunger
@onready var health_icon: NeedIcon = get_node_or_null("LeftDock/Needs/HealthRow/Icon") as NeedIcon
@onready var hunger_icon: NeedIcon = get_node_or_null("LeftDock/Needs/HungerRow/Icon") as NeedIcon
@onready var wanted_meter: Control = get_node_or_null("Wanted") as Control
@onready var wanted_label: Label = get_node_or_null("Wanted/Label") as Label
@onready var wanted_fill: ColorRect = get_node_or_null("Wanted/Track/Fill") as ColorRect
@onready var compass: Control = get_node_or_null("Compass") as Control
@onready var quest_marks: Control = get_node_or_null("QuestWorldMarkers") as Control
@onready var top_left: Control = get_node_or_null("TopLeft") as Control
@onready var quest_tracker: Control = get_node_or_null("QuestTracker") as Control

var _player: Player
var _hot_slots: Array[HudHotIcon] = []
var _hotbar_armed: bool = false
## Hands-only prop drawn into the selected slot (Variant: it may be freed).
var _hands_shown: Variant = null
var _hints: InputHints
var _build_item: ItemData
var _build_valid: bool = false
var _drill_item: ItemData
var _drill_valid: bool = false
## Crouch rim, damage arcs and the even hurt flash ([ScreenVignette]).
var _vignette: ScreenVignette
## Process frame of the last directional hit ([method _on_hurt]): its health
## drop skips the even flash.
var _hurt_frame := -1
var _poison: ColorRect
var _poison_mat: ShaderMaterial
var _hit_tween: Tween
var _death_recap: DeathRecap
var _heist_recap: DeathRecap
var _heist_timer: PanelContainer
var _heist_timer_label: Label
var _heist_timer_title: Label
var _spectate_label: Label
var _sleep_wait: PanelContainer
var _sleep_wait_label: Label
## Top-center OBJECTIVE COMPLETE / respect / promotion card and its queue.
var _obj_banner: HudPopup
## "title\nbody" of the [method queue_notice] card playing now ("" for none).
var _notice_playing := ""
## WANTED meter (under the compass): its red corner brackets and pop-in.
var _wanted_marks: Juicy.HoverBrackets
var _wanted_tween: Tween
## &"wanted" / &"arrest" / &"investigating" as last shown on the meter.
var _wanted_shown: StringName = &""
## GETTING HANDCUFFED: label and meter under the crosshair while an officer
## cuffs the local player ([method _update_cuff_meter]).
var _cuff_box: Control
var _cuff_fill: ColorRect
var _cuff_shown := 0.0
var _obj_queue: Array[Dictionary] = []
## An UNLOCKED card is waiting for the HEIST COMPLETE summary to close
## ([method _unlock_held]); one retry timer at a time.
var _unlock_wait := false
## Seconds between checks while an UNLOCKED card waits.
const UNLOCK_WAIT_STEP := 0.5
var _heist_failed_card: DeathRecap
var _sleep_fade: ColorRect
var _sleep_fade_tween: Tween
var _gas_meter: FuelGauge
var _hints_wait := 0.0
## [method _hints_mode] when the prompts were last built.
var _hints_mode_was := -1
## The focused target and its printer / pot readout, looked up once per target
## (both walk up the tree).
var _readout_for := 0
## The furniture socket under the crosshair this frame ([method StorageSockets.aim]).
var _socket_aim: Dictionary = {}
## Corner outlines on the free sockets of the furniture looked into.
var _socket_boxes: StorageSocketBoxes
var _readout: Node
var _has_readout := false
var _chat: HudChat
var _pickups: HudPickupFeed
var _toasts: HudToasts
## Bottom-right stack of worn armor wearing out.
var _armor_wear: HudArmorWear
## Red lights round the screen edges as a heist goes live.
var _screen_sweep: ScreenSweep
## Big centre HEIST STARTED! / MISSION STARTED! card that plays with the
## sweep ([method play_start_card]). Top cards wait while it plays.
var _start_card: HudPopup
## Bumped by [method clear_session] so a start card still waiting for the
## player to load in is dropped.
var _start_token := 0
## The run was live at the last [signal Heists.heists_changed].
var _run_was_live := false
## Start card size and where its top edge sits (share of screen height): the
## middle of the screen, clear of the crosshair.
const START_CARD_WIDTH := 620.0
const START_CARD_TOP := 0.3
const START_CARD_HOLD := 1.8
## Corner widget (warp root) -> its tilt material, shared by its whole tree.
var _warp_mats: Dictionary = {}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_to_group(&"hud")
	_build_vignette()
	_build_poison_screen()
	_build_death_recap()
	_build_heist_recap()
	_build_heist_failed_card()
	_build_heist_timer()
	_build_heist_spectate()
	_build_sleep_wait()
	_build_buffs()
	_build_sleep_fade()
	_build_hotbar()
	_build_chat()
	_build_gas_meter()
	_build_input_hints()
	_armor_wear = HudArmorWear.new()
	add_child(_armor_wear)
	add_child(PayGuide.new())
	_toasts = HudToasts.new()
	add_child(_toasts)
	add_child(HudSaveNote.new())
	_screen_sweep = ScreenSweep.new()
	add_child(_screen_sweep)
	_apply_health_stripes()
	if hit_marker != null:
		if hit_marker.size.length_squared() > 0.01:
			hit_marker.pivot_offset = hit_marker.size * 0.5
		hit_marker.rotation = deg_to_rad(45.0)
		hit_marker.visible = false
		hit_marker.mouse_filter = Control.MOUSE_FILTER_IGNORE

	hold_bar.visible = false
	if wanted_meter != null:
		wanted_meter.visible = false
		# Red corner brackets round the meter, like a hovered window button.
		_wanted_marks = Juicy.HoverBrackets.new()
		_wanted_marks.name = "WantedBrackets"
		_wanted_marks.color = WANTED_RED
		wanted_meter.add_child(_wanted_marks)
	_build_cuff_meter()

	GameState.money_changed.connect(_on_money_changed)
	if not GameState.bank_changed.is_connected(_refresh_economy):
		GameState.bank_changed.connect(_refresh_economy)
	GameState.tier_changed.connect(_on_tier_changed)
	GameState.state_synced.connect(_refresh_economy)
	GameState.bill_paid.connect(_on_bill_paid)
	UIManager.local_player_changed.connect(_bind_player)
	UIManager.window_stack_changed.connect(_sync_sheet_chrome)
	visibility_changed.connect(_keep_off_menu)
	UIManager.gameplay_focus_changed.connect(func(_captured: bool) -> void: _keep_off_menu())
	if Net != null and not Net.session_ended.is_connected(_on_session_ended):
		Net.session_ended.connect(_on_session_ended)

	if QuestLog != null and not QuestLog.objective_completed.is_connected(_on_objective_completed):
		QuestLog.objective_completed.connect(_on_objective_completed)
	if QuestLog != null and not QuestLog.milestone.is_connected(_on_milestone):
		QuestLog.milestone.connect(_on_milestone)
	if Gangs != null and not Gangs.objective_completed.is_connected(_on_objective_completed):
		Gangs.objective_completed.connect(_on_objective_completed)
	if QuestLog != null and not QuestLog.sleep_started.is_connected(_on_sleep_started):
		QuestLog.sleep_started.connect(_on_sleep_started)
	if Gangs != null and not Gangs.respect_popup.is_connected(_on_respect_popup):
		Gangs.respect_popup.connect(_on_respect_popup)
	if Unlocks != null and not Unlocks.feature_unlocked.is_connected(_on_feature_unlocked):
		Unlocks.feature_unlocked.connect(_on_feature_unlocked)
	if Heists != null:
		if not Heists.objective_completed.is_connected(_on_objective_completed):
			Heists.objective_completed.connect(_on_objective_completed)
		if not Heists.heist_completed.is_connected(_on_heist_completed):
			Heists.heist_completed.connect(_on_heist_completed)
		if not Heists.heist_failed.is_connected(_on_heist_failed):
			Heists.heist_failed.connect(_on_heist_failed)
		if not Heists.heist_wiped.is_connected(_on_heist_wiped):
			Heists.heist_wiped.connect(_on_heist_wiped)
		if not Heists.heist_started.is_connected(_on_heist_started):
			Heists.heist_started.connect(_on_heist_started)
		if not Heists.heists_changed.is_connected(_refresh_heist_timer):
			Heists.heists_changed.connect(_refresh_heist_timer)
		if not Heists.heists_changed.is_connected(_drop_start_card_on_end):
			Heists.heists_changed.connect(_drop_start_card_on_end)

	if UIManager.local_player != null:
		_bind_player(UIManager.local_player)
	_refresh_economy()
	UITheme.apply_tree(self)
	# Built after the font pass so the card keeps its bold faces.
	_build_objective_banner()
	if wanted_label != null:
		UITheme.apply_label(wanted_label, true)
	_sync_sheet_chrome()
	_build_warp.call_deferred()


# --------------------------------------------------------------------------
# Corner tilt
# --------------------------------------------------------------------------

## The fixed HUD (vitals, quick slots, objectives, hints, timers) hangs on a
## concave screen: each corner widget turns a couple of degrees toward the
## middle around its outer corner, with a light perspective squeeze of its
## inner end ([constant WARP_SHADER]). Rigid, so nothing stretches. Every
## widget has its own material (pivot, turn direction); widgets built later
## under a root pick it up through [signal SceneTree.node_added]. World-pinned
## layers (markers, prompts, crosshair) and full-screen cards stay flat.
func _build_warp() -> void:
	for root: Control in _warp_roots():
		var mat := ShaderMaterial.new()
		mat.shader = WARP_SHADER
		_warp_mats[root] = mat
		_warp_tree(root, mat)
		var box := _warp_box_node(root)
		if not box.item_rect_changed.is_connected(_sync_warp):
			box.item_rect_changed.connect(_sync_warp)
	if not get_tree().node_added.is_connected(_on_node_added_warp):
		get_tree().node_added.connect(_on_node_added_warp)
	if not get_viewport().size_changed.is_connected(_sync_warp):
		get_viewport().size_changed.connect(_sync_warp)
	_sync_warp()


func _warp_roots() -> Array[Control]:
	var out: Array[Control] = []
	# The compass and the chat log clip their contents, so they stay flat.
	for node: Variant in [top_left, quest_tracker, left_dock, wanted_meter, _hints,
			_gas_meter, _heist_timer, _armor_wear]:
		if node is Control and is_instance_valid(node):
			out.append(node as Control)
	return out


## The control whose rect a warp root turns around: the root itself, or for
## the quest tracker (a full-screen layer) its panel. Pivoting the tracker on
## the screen's corner swung it off the left edge at a small UI Scale.
func _warp_box_node(root: Control) -> Control:
	if root == quest_tracker:
		var panel := quest_tracker.get(&"panel") as Control
		if panel != null:
			return panel
	return root


func _warp_tree(node: Node, mat: ShaderMaterial) -> void:
	_warp_one(node, mat)
	for child: Node in node.get_children():
		_warp_tree(child, mat)


func _warp_one(node: Variant, mat: ShaderMaterial) -> void:
	if not is_instance_valid(node):
		return
	var item := node as CanvasItem
	if item == null:
		return
	if item.material == null:
		item.material = mat
	elif item.material is ShaderMaterial and (item.material as ShaderMaterial).shader == STRIPE_SHADER:
		# The health bar's stripes carry the same tilt code ([method _sync_warp]).
		_sync_warp()


func _on_node_added_warp(node: Node) -> void:
	if _warp_mats.is_empty() or not (node is CanvasItem) or not is_ancestor_of(node):
		return
	for root: Control in _warp_mats:
		if is_instance_valid(root) and (root == node or root.is_ancestor_of(node)):
			_warp_one.call_deferred(node, _warp_mats[root])
			return


func _sync_warp() -> void:
	if _warp_mats.is_empty() or not is_inside_tree():
		return
	var screen := get_viewport_rect().size
	for root: Control in _warp_mats:
		if is_instance_valid(root):
			_set_warp(_warp_mats[root], root, screen)
	if health_bar != null and health_bar.material is ShaderMaterial and left_dock != null:
		_set_warp(health_bar.material as ShaderMaterial, left_dock, screen)


## Pivot on the widget's outer corner (the one nearest the screen corner);
## the inner end turns toward the middle.
func _set_warp(mat: ShaderMaterial, root: Control, screen: Vector2) -> void:
	var box := _warp_box_node(root).get_global_rect()
	var side := Vector2(signf(box.get_center().x - screen.x * 0.5), signf(box.get_center().y - screen.y * 0.5))
	if side.x == 0.0:
		side.x = -1.0
	if side.y == 0.0:
		side.y = 1.0
	var pivot := Vector2(box.end.x if side.x > 0.0 else box.position.x,
		box.end.y if side.y > 0.0 else box.position.y)
	mat.set_shader_parameter(&"hud_pivot", pivot)
	mat.set_shader_parameter(&"hud_angle", deg_to_rad(hud_tilt_degrees) * side.x * side.y)
	mat.set_shader_parameter(&"hud_squeeze", hud_squeeze)
	mat.set_shader_parameter(&"hud_inward", -side.x)
	mat.set_shader_parameter(&"hud_span", maxf(box.size.x, 1.0))


func _build_vignette() -> void:
	_vignette = ScreenVignette.new()
	add_child(_vignette)
	move_child(_vignette, 0)


func vignette() -> ScreenVignette:
	return _vignette


## The crouch rim shows while the local player crouches on foot in play: not
## in a window, a cinematic, a car, a seat, dead, downed or spectating.
func _crouch_vignette_wanted() -> bool:
	if _player == null or not is_instance_valid(_player) or not _player.is_local:
		return false
	if not UIManager.gameplay_has_focus():
		return false
	if _player.is_in_vehicle() or _player.is_sitting() or _player.is_dead() \
			or _player.is_downed() or _player.is_spectating() or _player.is_cinematic_body():
		return false
	return _player.is_crouched()


## A hit with a source on the local player ([signal Player.hurt]).
func _on_hurt(from: Vector3, dealt: float) -> void:
	if _vignette == null:
		return
	_hurt_frame = Engine.get_process_frames()
	_vignette.add_hit(from, dealt)


## Food poisoning overlay ([FoodSickness]); drawn under the rest of the HUD.
func _build_poison_screen() -> void:
	_poison_mat = ShaderMaterial.new()
	_poison_mat.shader = load("res://shaders/poison_screen.gdshader")
	_poison = ColorRect.new()
	_poison.name = "PoisonScreen"
	_poison.set_anchors_preset(Control.PRESET_FULL_RECT)
	_poison.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_poison.material = _poison_mat
	_poison.visible = false
	add_child(_poison)
	move_child(_poison, 1)


func _update_poison_screen() -> void:
	if _poison == null:
		return
	var k := _player.sickness.amount() if _player != null and _player.sickness != null else 0.0
	_poison.visible = k > 0.001
	if _poison.visible:
		_poison_mat.set_shader_parameter(&"intensity", k)


## A health drop with no directional hit this frame: the even red rim.
func _flash_hurt() -> void:
	if _vignette != null and _hurt_frame != Engine.get_process_frames():
		_vignette.pulse()


func flash_hit_marker(killed: bool) -> void:
	if hit_marker == null:
		return
	var color := HIT_MARKER_KILL if killed else HIT_MARKER_WHITE
	for child: Node in hit_marker.get_children():
		var arm := child as ColorRect
		if arm != null:
			arm.color = color
	if hit_marker.size.length_squared() > 0.01:
		hit_marker.pivot_offset = hit_marker.size * 0.5
	hit_marker.visible = true
	hit_marker.modulate = Color.WHITE
	hit_marker.scale = Vector2.ONE * 1.22
	if _hit_tween != null and _hit_tween.is_valid():
		_hit_tween.kill()
	_hit_tween = create_tween()
	_hit_tween.tween_property(hit_marker, ^"scale", Vector2.ONE, 0.08)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_hit_tween.tween_property(hit_marker, ^"modulate", Color(1, 1, 1, 0), 0.28)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_hit_tween.tween_callback(func() -> void:
		if hit_marker != null:
			hit_marker.visible = false
			hit_marker.modulate = Color.WHITE
			hit_marker.scale = Vector2.ONE)


func _build_gas_meter() -> void:
	_gas_meter = FuelGauge.new()
	_gas_meter.name = "GasMeter"
	_gas_meter.visible = false
	_gas_meter.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_gas_meter.offset_left = -FuelGauge.SIZE * 0.5
	_gas_meter.offset_right = FuelGauge.SIZE * 0.5
	_gas_meter.offset_top = -FuelGauge.SIZE - 28.0
	_gas_meter.offset_bottom = -28.0
	add_child(_gas_meter)


func _update_gas_meter() -> void:
	if _gas_meter == null:
		return
	var car: Vehicle = null
	var garage := UIManager.find_window(&"car_customize")
	if _player != null and _player.is_driving() and not _death_recap_open() \
			and (garage == null or not garage.is_open):
		car = _player.current_vehicle()
	var show := car != null
	if _gas_meter.visible != show:
		_gas_meter.visible = show
		if show:
			_gas_meter.snap(car.net_fuel)
	if show:
		_gas_meter.value = car.net_fuel


func _build_chat() -> void:
	_chat = HudChat.new()
	add_child(_chat)
	# Pickup cards stack just above the chat box.
	_pickups = HudPickupFeed.new()
	add_child(_pickups)


func _build_hotbar() -> void:
	if hotbar == null:
		return
	for child: Node in hotbar.get_children():
		child.queue_free()
	_hot_slots.clear()
	for _i in Inventory.HOTBAR_SIZE:
		var cell := HudHotIcon.new()
		cell.setup()
		hotbar.add_child(cell)
		_hot_slots.append(cell)


func _bind_player(player: Node) -> void:
	if _player != null and is_instance_valid(_player):
		if _player.bank_changed.is_connected(_on_bank_changed):
			_player.bank_changed.disconnect(_on_bank_changed)
		if _player.armor_changed.is_connected(_on_armor_changed):
			_player.armor_changed.disconnect(_on_armor_changed)
	_player = player as Player
	if _vignette != null:
		_vignette.clear()
		_vignette.player = _player
	if _player == null:
		return
	if not _player.hurt.is_connected(_on_hurt):
		_player.hurt.connect(_on_hurt)
	if not _player.bank_changed.is_connected(_on_bank_changed):
		_player.bank_changed.connect(_on_bank_changed)
	_hotbar_armed = false
	_player.inventory.changed.connect(_refresh_hotbar)
	_player.inventory.changed.connect(_refresh_economy)
	_player.inventory.selected_changed.connect(_on_selection_changed)
	if not _player.magazine_changed.is_connected(_refresh_hotbar):
		_player.magazine_changed.connect(_refresh_hotbar)
	if not _player.holster_changed.is_connected(_on_holster_changed):
		_player.holster_changed.connect(_on_holster_changed)
	if not _player.holster_marks_changed.is_connected(_refresh_hotbar):
		_player.holster_marks_changed.connect(_refresh_hotbar)
	if not _player.armor_changed.is_connected(_on_armor_changed):
		_player.armor_changed.connect(_on_armor_changed)
	_player.stats_changed.connect(_on_stats_changed)
	if not _player.health_changed.is_connected(_on_health_changed):
		_player.health_changed.connect(_on_health_changed)
	_player.interaction.focus_changed.connect(_on_focus_changed)
	_player.interaction.hold_progress.connect(_on_hold_progress)
	_player.builder.preview_changed.connect(_on_build_preview)
	if _player.store_build != null and not _player.store_build.changed.is_connected(_sync_sheet_chrome):
		_player.store_build.changed.connect(_sync_sheet_chrome)
	if _player.drill != null:
		_player.drill.hold_progress.connect(_on_hold_progress)
		_player.drill.preview_changed.connect(_on_drill_preview)

	_refresh_hotbar()
	_on_selection_changed(_player.inventory.selected_index)
	_on_stats_changed(_player.hunger)
	_on_health_changed(_player.health, _player.max_health)
	_refresh_economy()


## The HUD (bars, hot bar, chat) belongs to play only: whoever shows it while
## no session is in play (a join that failed or a session that ended while
## its reveal or a recap card still ran, the title screen, the loading card)
## sees it go again before the frame draws.
func _keep_off_menu() -> void:
	if visible and not UIManager.gameplay_active:
		(func() -> void:
			if not UIManager.gameplay_active:
				visible = false).call_deferred()


func _process(delta: float) -> void:
	_update_socket_aim()
	_update_prompt()
	_update_gas_meter()
	_hints_wait -= delta
	var mode := _hints_mode()
	if _hints_wait <= 0.0 or mode != _hints_mode_was:
		_hints_wait = HINTS_SECONDS
		_hints_mode_was = mode
		_update_input_hints()
	_watch_hands()
	_update_police_hud()
	_update_sleep_wait()
	_update_heist_timer()
	_layout_top_stack(delta)
	_update_heist_spectate()
	_update_poison_screen()
	if _vignette != null:
		_vignette.set_crouch(_crouch_vignette_wanted())


## Top-centre column under the compass: the heist timer, then WANTED, then
## the objective card. Each slides up when the one above it is hidden, so the
## timer and WANTED never sit on the compass or on each other.
func _layout_top_stack(delta: float = 0.0) -> void:
	var y := TOP_STACK_Y
	if _heist_timer != null and _heist_timer.visible:
		_heist_timer.offset_top = y
		_heist_timer.offset_bottom = y + HEIST_TIMER_H
		y += maxf(_heist_timer.size.y, HEIST_TIMER_H) + TOP_STACK_GAP
	if wanted_meter != null:
		var h := WANTED_H
		wanted_meter.offset_top = y + WANTED_PAD
		wanted_meter.offset_bottom = y + WANTED_PAD + h
		if wanted_meter.visible:
			y += WANTED_PAD + h + TOP_STACK_GAP
	if _obj_banner == null:
		return
	var top := maxf(y + 12.0, BANNER_TOP)
	# The objective card waits for its slot: it never jumps up while playing.
	# WANTED popping in over a card that is up (a safe breach's alarm, HEIST
	# BLOWN as the clock runs out) slides the card down out of its way.
	if not _obj_banner.visible:
		_obj_banner.offset_top = top
		_obj_banner.offset_bottom = top
	elif _obj_banner.offset_top < top:
		var step := BANNER_MAKE_ROOM_SPEED * delta if delta > 0.0 else top
		_obj_banner.offset_top = minf(_obj_banner.offset_top + step, top)
		_obj_banner.offset_bottom = _obj_banner.offset_top


## Snack / drink buff chips just over the health bar.
func _build_buffs() -> void:
	var needs := get_node_or_null(^"LeftDock/Needs")
	if needs == null:
		return
	var chips := HudBuffs.new()
	chips.name = "BuffChips"
	needs.add_child(chips)
	needs.move_child(chips, 0)


func _build_objective_banner() -> void:
	_obj_banner = HudPopup.new()
	_obj_banner.finished.connect(_play_next_objective)
	add_child(_obj_banner)
	_build_start_card()


## The HUD card, scaled up and hung in the middle of the screen.
func _build_start_card() -> void:
	_start_card = HudPopup.new()
	_start_card.width = START_CARD_WIDTH
	_start_card.title_size = 58
	_start_card.kicker_size = 20
	_start_card.finished.connect(_play_next_objective)
	add_child(_start_card)
	_start_card.name = "StartCard"
	_start_card.anchor_top = START_CARD_TOP
	_start_card.anchor_bottom = START_CARD_TOP
	_start_card.offset_top = 0.0
	_start_card.offset_bottom = 0.0


## A run that ends (done, failed, aborted) while its start card is still up
## drops the card at once, so it never sits over the end card and the
## waiting top cards go on.
func _drop_start_card_on_end() -> void:
	var live := not Heists.is_idle()
	if _run_was_live and not live:
		_start_token += 1
		if _start_card != null and _start_card.is_playing():
			_start_card.stop()
			_play_next_objective()
	_run_was_live = live


## The start card (smoke tests, captures).
func start_card() -> HudPopup:
	return _start_card


## Screen y of the objective card's bottom edge while one is up, else -1.
## [UIManager]'s top toasts keep under it ([method UIManager.toast_column_top]).
func top_card_bottom() -> float:
	if _obj_banner == null or not _obj_banner.is_visible_in_tree():
		return -1.0
	return _obj_banner.get_global_rect().end.y


## Steps get the light card (no backdrop, no sweep) so the real finish below
## stands out.
func _on_objective_completed(_id: StringName, text: String) -> void:
	_queue_banner("OBJECTIVE COMPLETE", text, {"plain": true})


## MISSION / JOB COMPLETE: the full card, held a little longer.
func _on_milestone(title: String, text: String, sub: String) -> void:
	_queue_banner(title, text, {"hold": 3.0, "milestone": true, "sub": sub})


func _on_feature_unlocked(_id: StringName, row: Dictionary) -> void:
	queue_unlock(row)


## UNLOCKED: the full card with the feature's icon on a framed plate, its
## name, a one-line blurb and where to find it. [param row] is an
## [UnlockCatalog] row: title, where, blurb, glyph ([method HubTile.paint_glyph];
## an unknown one draws the open padlock) and an optional icon texture path.
## A job's card (a row with `heist`) has no where line: its blurb,
## [constant UnlockCatalog.MISSION_CARD_LINE], already names the planner;
## a row with `card` shows only that line (upgrades, real estate, Zakaria).
func queue_unlock(row: Dictionary) -> void:
	var glyph := StringName(row.get("glyph", &""))
	if not HubTile.has_glyph(glyph):
		glyph = &"lock_open"
	_queue_banner("UNLOCKED", String(row.get("title", "")), {
		"kind": &"unlock",
		"sub": "" if row.has("heist") or row.has("card") else String(row.get("where", "")),
		"blurb": String(row.get("card", row.get("blurb", ""))),
		"glyph": glyph,
		"icon": String(row.get("icon", "")),
		"hold": 3.4,
	})


## Respect popup, same slot as OBJECTIVE COMPLETE: "KASTEL RESPECT +100" with
## the current rank band filling up under it. A promotion fills to the edge,
## wraps into the new rank and finishes with a PROMOTED banner.
func _on_respect_popup(gang: StringName, before: int, after: int) -> void:
	var moved := after - before
	if moved == 0:
		return
	var title := "%s RESPECT  %s%d" % [
		GangCatalog.short_name(gang).to_upper(), "+" if moved > 0 else "", moved]
	var body := "Now at %d" % after
	var extra := {"gain": moved > 0}
	var family := gang == FamilyRanks.family_id()
	if family:
		extra["steps"] = _respect_steps(before, after)
	_queue_banner(title, body, extra)
	if family and FamilyRanks.rank_index(FamilyRanks.rank_id(after)) \
			> FamilyRanks.rank_index(FamilyRanks.rank_id(before)):
		_queue_banner("PROMOTED", FamilyRanks.label_of(FamilyRanks.rank_id(after)).to_upper())


## Bar segments for a respect move: one while the rank holds, two when it
## changes (fill or drain to the edge, then carry on in the new rank).
func _respect_steps(before: int, after: int) -> Array:
	var from_rank := FamilyRanks.rank_id(before)
	var to_rank := FamilyRanks.rank_id(after)
	var f0 := FamilyRanks.band_fraction(before)
	var f1 := FamilyRanks.band_fraction(after)
	if from_rank == to_rank:
		return [_respect_step(from_rank, f0, f1)]
	if FamilyRanks.rank_index(to_rank) > FamilyRanks.rank_index(from_rank):
		return [_respect_step(from_rank, f0, 1.0), _respect_step(to_rank, 0.0, f1)]
	return [_respect_step(from_rank, f0, 0.0), _respect_step(to_rank, 1.0, f1)]


func _respect_step(rank: StringName, from_fill: float, to_fill: float) -> Dictionary:
	var idx := FamilyRanks.rank_index(rank)
	var next_label := "MAX"
	if idx + 1 < FamilyRanks.RANKS.size():
		next_label = String(FamilyRanks.RANKS[idx + 1].get("label", "")).to_upper()
	return {
		"left": FamilyRanks.label_of(rank).to_upper(),
		"right": next_label,
		"from": from_fill,
		"to": to_fill,
	}


## A place turning you away (a Car Pimp bay and a car you did not buy): the
## top-center card with [param title] (the place) over [param body], in the
## warning colour with the UI error blip, held briefly. One per place and line
## at a time: a repeat while it waits or plays is dropped.
func queue_notice(title: String, body: String) -> void:
	for row: Dictionary in _obj_queue:
		if bool(row.get("notice", false)) and row.get("title") == title and row.get("body") == body:
			return
	if _obj_banner != null and _obj_banner.is_playing() and _notice_playing == title + "\n" + body:
		return
	_queue_banner(title, body, {"notice": true, "hold": 2.2})


## Every banner plays as a top-center card, one at a time. The chat log stays
## for player chat and world events ([method UIManager.world_event]).
func _queue_banner(title: String, body: String, extra: Dictionary = {}) -> void:
	var line := body.strip_edges()
	if line.is_empty():
		return
	var row := {"title": title, "body": line}
	row.merge(extra)
	_obj_queue.append(row)
	if _obj_banner != null and not _obj_banner.is_playing():
		_play_next_objective()


func _play_next_objective() -> void:
	if _obj_banner == null or _obj_queue.is_empty() or _obj_banner.is_playing():
		return
	# One card at a time: the top cards (OBJECTIVE COMPLETE, UNLOCKED, ...)
	# wait for the big start card in the middle.
	if _start_card != null and _start_card.is_playing():
		return
	var row: Dictionary = _obj_queue[0]
	if StringName(row.get("kind", &"")) == &"unlock" and _unlock_held():
		# A rank reached at a heist's finish: the job cards wait for the
		# summary cinematic instead of playing under it.
		if not _unlock_wait:
			_unlock_wait = true
			get_tree().create_timer(UNLOCK_WAIT_STEP).timeout.connect(func() -> void:
				_unlock_wait = false
				_play_next_objective())
		return
	_obj_queue.remove_at(0)
	var bad := not bool(row.get("gain", true)) or ["HEIST BLOWN", "JOB FAILED"].has(String(row.get("title", "")))
	row["tone"] = UITheme.ERROR if bad else UITheme.TEXT
	var notice := bool(row.get("notice", false))
	_notice_playing = "%s\n%s" % [row.get("title", ""), row.get("body", "")] if notice else ""
	if notice:
		row["tone"] = UITheme.WARN
		Sfx.play_ui(&"ui_error", -10.0)
	elif bad:
		Sfx.play_ui(&"destroy", -12.0)
	elif StringName(row.get("kind", &"")) == &"unlock":
		# The mission sting a step up, so an unlock right after a MISSION
		# COMPLETE does not just repeat it.
		Sfx.play_ui(&"mission_completed", -5.0, 1.12)
	elif bool(row.get("milestone", false)):
		# A whole mission, job or heist is done: the big sting.
		Sfx.play_ui(&"mission_completed", -4.0)
	else:
		Sfx.play_ui(&"objective_done", -12.0)
	_obj_banner.play(row)


## The HEIST COMPLETE / MISSION summary owns the screen right now.
func _unlock_held() -> bool:
	var summary := UIManager.find_window(&"heist_summary")
	return summary != null and summary.is_open


func _build_sleep_fade() -> void:
	_sleep_fade = ColorRect.new()
	_sleep_fade.name = "SleepFade"
	_sleep_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_sleep_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sleep_fade.color = Color(0, 0, 0, 0)
	_sleep_fade.visible = false
	_sleep_fade.z_index = 80
	add_child(_sleep_fade)


func _on_sleep_started() -> void:
	var fade_in := QuestLog.SLEEP_FADE_IN if QuestLog != null else 0.55
	var hold := QuestLog.SLEEP_HOLD if QuestLog != null else 0.4
	play_black_fade(fade_in, hold, 0.75)


## Screen to black over [param fade_in], hold, then back over [param fade_out]
## (sleeping, a taxi ride).
func play_black_fade(fade_in: float, hold: float, fade_out: float) -> void:
	if _sleep_fade == null:
		return
	_sleep_fade.visible = true
	_sleep_fade.color = Color(0, 0, 0, 0)
	if _sleep_fade_tween != null and _sleep_fade_tween.is_valid():
		_sleep_fade_tween.kill()
	_sleep_fade_tween = create_tween()
	_sleep_fade_tween.tween_property(_sleep_fade, ^"color:a", 1.0, fade_in)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_sleep_fade_tween.tween_interval(hold)
	_sleep_fade_tween.tween_property(_sleep_fade, ^"color:a", 0.0, fade_out)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_sleep_fade_tween.tween_callback(func() -> void:
		if _sleep_fade != null:
			_sleep_fade.visible = false)


func _build_sleep_wait() -> void:
	_sleep_wait = PanelContainer.new()
	_sleep_wait.name = "SleepWait"
	_sleep_wait.visible = false
	_sleep_wait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sleep_wait.set_anchors_preset(Control.PRESET_CENTER)
	_sleep_wait.offset_left = -210.0
	_sleep_wait.offset_top = -56.0
	_sleep_wait.offset_right = 210.0
	_sleep_wait.offset_bottom = 56.0
	_sleep_wait.add_theme_stylebox_override("panel",
		UITheme.flat(Color(UITheme.PANEL, 0.92), UITheme.ACCENT, 1, 10, UITheme.RADIUS_WINDOW))
	_sleep_wait_label = Label.new()
	_sleep_wait_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sleep_wait_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_sleep_wait_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sleep_wait_label.text = "Waiting for other players"
	_sleep_wait.add_child(_sleep_wait_label)
	add_child(_sleep_wait)


func _update_sleep_wait() -> void:
	if _sleep_wait == null:
		return
	var waiting := QuestLog != null and QuestLog.is_waiting_sleep()
	var local := UIManager.local_player as Player if UIManager != null else null
	var mine := local != null and QuestLog.is_sleeper(local.peer_id)
	_sleep_wait.visible = waiting and mine
	if _sleep_wait.visible:
		_sleep_wait_label.text = "Waiting for other players"


func _build_death_recap() -> void:
	_death_recap = DeathRecap.new()
	_death_recap.name = "DeathRecap"
	add_child(_death_recap)


## [param header] replaces "Lost items:" for this card (an arrest says so).
## [param title]: the card's big word in place of YOU'RE COOKED for this play
## (BUSTED after the cuffs, [method Player._show_arrest_card]).
func show_death_recap(lost: Array, header: String = "", title: String = "") -> void:
	_set_gameplay_chrome_visible(false)
	if prompt != null:
		prompt.hide_prompt()
	if _death_recap != null:
		_death_recap.configure(title if not title.is_empty() else DeathRecap.TITLE_TEXT,
			DeathRecap.HEADER_TEXT, DeathRecap.TITLE_COLOR)
		_death_recap.play(lost, header)


func hide_death_recap() -> void:
	if _death_recap != null:
		_death_recap.hide_now()
	if hold_bar != null:
		hold_bar.visible = false
	_sync_sheet_chrome()


## True while a full-screen card (death recap or HEIST FAILED) owns the screen.
func _death_recap_open() -> bool:
	return (_death_recap != null and _death_recap.is_playing()) \
		or (_heist_failed_card != null and _heist_failed_card.is_playing())


# --------------------------------------------------------------------------
# Session end
# --------------------------------------------------------------------------

## Every way out of a session (Pause > Leave, the host closing, a drop, a
## kick) emits [signal NetManager.session_ended]. The HUD outlives the world,
## so what the last session left up goes now, or the next save opens on it:
## YOU'RE COOKED and the heist cards, SPECTATING, queued objective cards, the
## sleep fade, hurt / hit flashes, toasts, chat and stale key hints.
func _on_session_ended(_reason: String) -> void:
	clear_session()


func clear_session() -> void:
	for card: DeathRecap in [_death_recap, _heist_recap, _heist_failed_card]:
		if card != null:
			card.hide_now()
	hide_heist_spectate()
	_obj_queue.clear()
	if _obj_banner != null:
		_obj_banner.stop()
	_start_token += 1
	if _start_card != null:
		_start_card.stop()
	if _sleep_fade_tween != null and _sleep_fade_tween.is_valid():
		_sleep_fade_tween.kill()
	if _sleep_fade != null:
		_sleep_fade.color = Color(0, 0, 0, 0)
		_sleep_fade.visible = false
	if _vignette != null:
		_vignette.clear()
	if _hit_tween != null and _hit_tween.is_valid():
		_hit_tween.kill()
	if hit_marker != null:
		hit_marker.visible = false
	if hold_bar != null:
		hold_bar.visible = false
	if prompt != null:
		prompt.hide_prompt()
	if _chat != null:
		_chat.clear()
	if _toasts != null:
		_toasts.clear()
	if _screen_sweep != null:
		_screen_sweep.stop()
	InputHints.clear_all()
	_sync_sheet_chrome()


# --------------------------------------------------------------------------
# Heists: red countdown + "HEIST COMPLETED" delivery recap
# --------------------------------------------------------------------------

func _build_heist_recap() -> void:
	_heist_recap = DeathRecap.new()
	_heist_recap.name = "HeistRecap"
	_heist_recap.configure("HEIST COMPLETED", "Delivered to HQ:", Color(0.36, 0.92, 0.42), true)
	add_child(_heist_recap)


## Full-screen "HEIST FAILED" card when the whole crew is down.
func _build_heist_failed_card() -> void:
	_heist_failed_card = DeathRecap.new()
	_heist_failed_card.name = "HeistFailedCard"
	_heist_failed_card.configure("HEIST FAILED", "Lost items:", Color(0.96, 0.18, 0.16), true, 0.72)
	_heist_failed_card.finished.connect(_sync_sheet_chrome)
	add_child(_heist_failed_card)


## Every peer, as the ready check completes: red lights run round the screen
## and the big HEIST STARTED! / MISSION STARTED! card plays in the middle.
func _on_heist_started(heist: StringName) -> void:
	_screen_sweep.play(ScreenSweep.HEIST_RED)
	play_start_card(heist)


## HEIST STARTED! or MISSION STARTED! (the catalog's kind) over the job's
## name: the HUD card at centre size, slammed in, held, folded away. A peer
## still loading in gets it once gameplay starts (dropped after the sweep's
## [constant ScreenSweep.HOLD_MS]). A new start replaces the one playing.
func play_start_card(heist: StringName) -> void:
	if _start_card == null:
		return
	_start_token += 1
	var token := _start_token
	var waited_from := Time.get_ticks_msec()
	while not UIManager.gameplay_active:
		if Time.get_ticks_msec() - waited_from > ScreenSweep.HOLD_MS:
			return
		await get_tree().create_timer(0.2).timeout
		if token != _start_token or not is_inside_tree():
			return
	var big := "MISSION STARTED!" if HeistCatalog.is_mission(heist) else "HEIST STARTED!"
	var job := String(HeistCatalog.heist(heist).get("name", ""))
	_start_card.stop()
	_start_card.play({
		"title": "",
		"body": Loc.upper(Loc.text(big)),
		"sub": Loc.upper(Loc.text(job), "", job),
		"tone": ScreenSweep.HEIST_RED,
		"slam": true,
		"hold": START_CARD_HOLD,
	})
	_start_card.visible = not _death_recap_open()
	Sfx.play_ui(&"intro_hit", -3.0, 0.85)


## The heist-start sweep (smoke tests).
func screen_sweep() -> ScreenSweep:
	return _screen_sweep


func _on_heist_wiped(info: Dictionary) -> void:
	hide_heist_spectate()
	var gear_safe := bool(info.get("gear_safe", false))
	var rows: Array = []
	var cash := int(info.get("cash", 0))
	if cash > 0:
		rows.append({"id": "money_bag", "count": cash})
	if _player != null:
		for entry: Variant in _player.last_death_lost:
			if typeof(entry) == TYPE_DICTIONARY:
				rows.append(entry)
		_player.last_death_lost = []
	var header := "Lost items:"
	var empty := "Nothing."
	if gear_safe:
		header = "Lost this run (your gear is safe):" if not rows.is_empty() \
			else "Your gear is safe. Plan it again at HQ."
		empty = "Nothing lost."
	# HQ raid (Hot Syndicate) and other heist-style wipes bring their own text.
	header = String(info.get("header", header))
	empty = String(info.get("empty", empty))
	if prompt != null:
		prompt.hide_prompt()
	if hold_bar != null:
		hold_bar.visible = false
	_set_gameplay_chrome_visible(false)
	Sfx.play_ui(&"destroy", -8.0)
	if _heist_failed_card != null:
		_heist_failed_card.play(rows, header, empty)


func _build_heist_timer() -> void:
	_heist_timer = PanelContainer.new()
	_heist_timer.name = "HeistTimer"
	_heist_timer.visible = false
	_heist_timer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_heist_timer.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_heist_timer.offset_left = -110.0
	_heist_timer.offset_right = 110.0
	_heist_timer.offset_top = TOP_STACK_Y
	_heist_timer.offset_bottom = TOP_STACK_Y + HEIST_TIMER_H
	_heist_timer.grow_horizontal = Control.GROW_DIRECTION_BOTH
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.02, 0.02, 0.78)
	style.border_color = Color(0.86, 0.14, 0.12, 0.9)
	style.set_border_width_all(2)
	style.set_corner_radius_all(0)
	style.set_content_margin_all(6.0)
	_heist_timer.add_theme_stylebox_override("panel", style)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 0)
	_heist_timer.add_child(col)
	_heist_timer_title = Label.new()
	_heist_timer_title.text = "HEIST"
	_heist_timer_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_heist_timer_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_heist_timer_title.add_theme_font_override("font", UITheme.font_title())
	_heist_timer_title.add_theme_font_size_override("font_size", 11)
	_heist_timer_title.add_theme_color_override("font_color", Color(0.95, 0.55, 0.5))
	col.add_child(_heist_timer_title)
	_heist_timer_label = Label.new()
	_heist_timer_label.text = "10:00"
	_heist_timer_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_heist_timer_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_heist_timer_label.add_theme_font_override("font", UITheme.font_title())
	_heist_timer_label.add_theme_font_size_override("font_size", 26)
	_heist_timer_label.add_theme_color_override("font_color", Color(0.96, 0.18, 0.16))
	_heist_timer_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_heist_timer_label.add_theme_constant_override("outline_size", 5)
	col.add_child(_heist_timer_label)
	add_child(_heist_timer)


func _refresh_heist_timer() -> void:
	if _heist_timer == null or Heists == null:
		return
	var show := Heists.timer_visible() and UIManager.gameplay_active and not _death_recap_open()
	if show and not _heist_timer.visible:
		_heist_timer.pivot_offset = _heist_timer.size * 0.5
		Juicy.punch(_heist_timer, 1.12, 0.3)
	_heist_timer.visible = show
	if _heist_timer_title != null:
		_heist_timer_title.text = Heists.active_heist_name().to_upper()


func _update_heist_timer() -> void:
	if _heist_timer == null or Heists == null:
		return
	var show := Heists.timer_visible() and UIManager.gameplay_active and not _death_recap_open()
	if _heist_timer.visible != show:
		_refresh_heist_timer()
	if not show:
		return
	var hours := Heists.hours_left()
	# BOMBS DEFUSED once a stopped clock holds (Heists.timer_label).
	_heist_timer_label.text = Heists.timer_label()
	# Pulse the digits during the last in-game hour (the last 30 real seconds).
	if hours < 1.0 and not Heists.clock_stopped():
		var t := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.008)
		_heist_timer_label.modulate = Color(1, 1, 1, lerpf(0.55, 1.0, t))
	else:
		_heist_timer_label.modulate = Color.WHITE


func _on_heist_completed(recap: Dictionary) -> void:
	hide_heist_spectate()
	if prompt != null:
		prompt.hide_prompt()
	if _death_recap != null and _death_recap.is_playing():
		_death_recap.hide_now()
	var summary := UIManager.find_window(&"heist_summary") as HeistSummaryWindow
	if summary != null:
		summary.play(recap)
		return
	# No summary window in this build: the old delivery card.
	var rows: Array = []
	for entry: Variant in recap.get("items", []):
		if typeof(entry) == TYPE_DICTIONARY:
			rows.append(entry)
	Sfx.play_ui(&"money", -6.0)
	if _heist_recap != null and not _death_recap_open():
		_heist_recap.play(rows)

func _on_heist_failed(_heist: StringName, reason: String) -> void:
	hide_heist_spectate()
	_queue_banner("HEIST BLOWN", reason)
	Sfx.play_ui(&"destroy", -10.0)


func _build_heist_spectate() -> void:
	_spectate_label = Label.new()
	_spectate_label.name = "HeistSpectate"
	_spectate_label.visible = false
	_spectate_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_spectate_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_spectate_label.offset_left = -220.0
	_spectate_label.offset_right = 220.0
	_spectate_label.offset_top = -92.0
	_spectate_label.offset_bottom = -28.0
	_spectate_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_spectate_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_spectate_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_spectate_label.add_theme_font_override("font", UITheme.font_title())
	_spectate_label.add_theme_font_size_override("font_size", 16)
	_spectate_label.add_theme_color_override("font_color", Color(0.96, 0.82, 0.18))
	_spectate_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_spectate_label.add_theme_constant_override("outline_size", 6)
	add_child(_spectate_label)


func show_heist_spectate(who: String) -> void:
	if _spectate_label == null:
		return
	var name := who.strip_edges()
	if name.is_empty():
		name = "crew"
	_spectate_label.text = "SPECTATING %s" % name.to_upper()
	_spectate_label.visible = true
	InputHints.publish(&"spectate", [["use_item", "Next player"]], "", UIThemeClassic.TEXT, 5)


func hide_heist_spectate() -> void:
	InputHints.clear(&"spectate")
	if _spectate_label != null:
		_spectate_label.visible = false


func _update_heist_spectate() -> void:
	if _spectate_label == null or _player == null:
		return
	if not _player.is_spectating():
		if _spectate_label.visible:
			hide_heist_spectate()
		return
	if _player.is_downed():
		_spectate_label.text = "DOWNED  %ds\nWait for a revive" % ceili(_player.downed_seconds_left())
		_spectate_label.visible = true
		InputHints.clear(&"spectate")
		return
	show_heist_spectate(_player.spectate_target_name())


func _set_gameplay_chrome_visible(on: bool) -> void:
	for node: CanvasItem in [
		crosshair, left_dock, prompt, hold_bar, top_left,
		wanted_meter, compass, quest_marks, quest_tracker, _chat, _pickups,
	]:
		if node != null:
			node.visible = on
	if _hints != null:
		_hints.suppressed = not on
	for card: HudPopup in [_obj_banner, _start_card]:
		if card == null:
			continue
		if not on:
			card.visible = false
		elif card.is_playing():
			card.visible = true


## The aim dot: first person only, and not when Settings > UI > Crosshair is
## off ([member GameConfig.show_crosshair]); the hit marker keeps showing.
func _crosshair_allowed() -> bool:
	return GameConfig.show_crosshair and (_player == null or not _player.is_third_person())


func _apply_crosshair_dot() -> void:
	if crosshair_dot != null:
		crosshair_dot.visible = _crosshair_allowed()


func _sync_sheet_chrome() -> void:
	if _death_recap_open():
		_set_gameplay_chrome_visible(false)
		return
	var sheet := UIManager.find_window(&"inventory")
	var atm := UIManager.find_window(&"atm")
	# Any lock game counts: the door pins, the ATM bars, the car dial.
	var pick: JuicyWindow = null
	for id: StringName in LOCK_GAMES:
		var game := UIManager.find_window(id)
		if game != null and (pick == null or game.is_open):
			pick = game
	var map := UIManager.find_window(&"map")
	var phone := UIManager.find_window(&"phone")
	var dressing := UIManager.find_window(&"clothing_shop")
	var garage := UIManager.find_window(&"car_customize")
	var open := (sheet != null and sheet.is_open) or (atm != null and atm.is_open) \
			or (pick != null and pick.is_open) or (map != null and map.is_open) \
			or (dressing != null and dressing.is_open) or (garage != null and garage.is_open)
	var phone_up := phone != null and phone.is_open and not open
	# The full-height build panel covers the left side: its widgets step aside.
	var build_panel := _player != null and _player.store_build != null and _player.store_build.menu_open()
	if left_dock != null:
		left_dock.visible = not open and not build_panel
	if _chat != null:
		_chat.visible = not open and not build_panel
	if _pickups != null:
		_pickups.visible = not open and not build_panel
	if _hints != null:
		_hints.suppressed = UIManager.has_blocking_window()
	if compass != null:
		compass.visible = not open and not phone_up
	if quest_marks != null:
		# Picking a lock keeps the NPC eye meters up so you can see someone
		# getting suspicious and back off; quest pins stay hidden.
		var picking := pick != null and pick.is_open
		var others_open := (sheet != null and sheet.is_open) or (atm != null and atm.is_open) \
				or (map != null and map.is_open)
		quest_marks.visible = (not open or (picking and not others_open)) and not phone_up
		if quest_marks is WorldWaypointLayer:
			(quest_marks as WorldWaypointLayer).eyes_only = picking
	if top_left != null:
		top_left.visible = (map == null or not map.is_open) and not build_panel
	# The tracker owns its own visibility (it hides behind the sheet), so ask
	# it to decide rather than forcing it back on after a death recap.
	if quest_tracker != null:
		if quest_tracker.has_method(&"refresh"):
			quest_tracker.call(&"refresh")
		else:
			quest_tracker.visible = true
		if build_panel:
			quest_tracker.visible = false
	if crosshair != null:
		var craft := _player != null and _player.has_method("is_craft_view") and _player.is_craft_view()
		crosshair.visible = not open and not craft and not phone_up
	_apply_crosshair_dot()


# --------------------------------------------------------------------------
# Inventory / hotbar
# --------------------------------------------------------------------------

func _refresh_hotbar() -> void:
	_apply_hotbar(false)
	_hints_dirty()


func _on_armor_changed() -> void:
	_refresh_hotbar()


func _on_selection_changed(_index: int) -> void:
	_hints_dirty()
	_apply_hotbar(_hotbar_armed)
	_hotbar_armed = true
	Sfx.play_ui(&"ui_hover", -20.0)


func _apply_hotbar(punch_held: bool) -> void:
	var inv := _player.inventory if _player != null else null
	var selected := inv.selected_index if inv != null else 0
	var carry := _player.carry if _player != null else null
	_hands_shown = carry.holding if carry != null and carry.holds_hands_only() else null
	# Put-away badges: the held slot shows what the hands really do (an E
	# grab's auto-holster too) and its key while X can bring it back.
	var key_works := _player != null and _player.can_holster() and not _player.blocks_slot_change()
	for i in _hot_slots.size():
		_hot_slots[i].show_slot(inv, i, i == selected)
		var away := false
		if _player != null:
			away = _player.is_weapon_holstered() if i == selected else _player.is_slot_holstered(i)
		_hot_slots[i].set_holstered(away, i == selected and key_works)
		if punch_held and i == selected:
			_hot_slots[i].punch()


func _on_holster_changed(_holstered: bool) -> void:
	_apply_hotbar(false)


## Redraws the hotbar when a hands-only prop is picked up or let go.
func _watch_hands() -> void:
	if _player == null or _player.carry == null:
		return
	var carry := _player.carry
	var now: Variant = carry.holding if carry.holds_hands_only() else null
	if now != _hands_shown:
		_refresh_hotbar()


# --------------------------------------------------------------------------
# Input hints (bottom-right box)
# --------------------------------------------------------------------------

## Which branch of [method _update_input_hints] applies, as bits: a change
## rebuilds the prompts the same frame.
func _hints_mode() -> int:
	if _player == null:
		return 0
	var carry := _player.carry
	var builder := _player.builder
	var drill := _player.drill
	var bits := 1
	if _player.is_dead() or _player.is_spectating() or _death_recap_open():
		bits |= 2
	if _player.is_in_vehicle():
		bits |= 4
		if _player.is_driving():
			bits |= 8
	if _player.is_store_building():
		bits |= 16
	if CircuitNet.is_linking():
		bits |= 32
	if _player.is_drawing_board():
		bits |= 64
	if builder != null:
		if builder.destroy_mode:
			bits |= 128
		if builder.is_previewing():
			bits |= 256
		if builder.placement_valid:
			bits |= 512
	if drill != null and drill.is_previewing():
		bits |= 1024
	if carry != null and carry.is_carrying():
		bits |= 2048
	if _player.is_weapon_holstered():
		bits |= 4096
	if _player.skate != null and _player.skate.is_riding():
		bits |= 8192
	return bits


## A signal changed what the hands or the crosshair hold: rebuild the
## prompts this frame.
func _hints_dirty() -> void:
	_hints_wait = 0.0


func _build_input_hints() -> void:
	_hints = InputHints.new()
	add_child(_hints)


## One source for every gameplay key prompt, most specific context first.
func _update_input_hints() -> void:
	if _player == null or _player.is_dead() or _death_recap_open() \
			or (_player.has_method("is_spectating") and _player.is_spectating()):
		InputHints.clear(&"hud")
		return
	var rows: Array = []
	var title := ""
	var tone := UIThemeClassic.TEXT
	var builder := _player.builder
	var drill := _player.drill
	if _player.is_in_vehicle():
		var car: Vehicle = _player.current_vehicle()
		if car != null and car.can_flip_upright():
			rows.append(["car_flip", "Flip upright"])
		elif car != null and car.can_respawn_at_garage(_player):
			# Wedged nose and tail in the map: the same key sends it to the crib.
			rows.append(["car_flip", "Respawn at garage"])
		rows.append(["interact", "Exit vehicle"])
		if _player.is_driving():
			rows.append(["jump", "Handbrake"])
		rows.append(["car_unstuck", "I'm Stuck"])
		if car != null:
			rows.append(["car_radio", "Radio off" if car.radio_is_on() else "Radio on"])
			if _player.is_driving():
				rows.append(["car_radio_next", "Change song"])
	elif _player.is_store_building():
		# Build mode's keys live here, panel open or tucked (the panel has none;
		# the trim frame already says BUILD / DESTROY MODE).
		rows = _player.store_build.hint_rows()
	elif CircuitNet.is_linking():
		title = ("Pipe from %s" if CircuitNet.linking_water() else "Wiring from %s") % CircuitNet.linking_label()
		tone = UIThemeClassic.ACCENT
		# LMB plugs into the device under the aim, else clips to the wall / ceiling.
		rows = [["use_item", CircuitNet.link_verb(_player)], ["alt_use_item", "Stop"]]
	elif _player.is_drawing_board():
		title = "Whiteboard"
		tone = UIThemeClassic.ACCENT
		rows = [["use_item", Loc.text("Draw", &"whiteboard")], ["alt_use_item", "Erase all"], ["interact", "Leave"]]
	elif builder != null and builder.is_previewing() and _build_item != null \
			and not builder.is_carried_preview():
		title = _build_item.display_name
		tone = UITheme.GOOD if _build_valid else UITheme.ERROR
		if MoneyPrinterCatalog.is_printer(_build_item.id):
			rows = [["use_item", "Mount  /  take out"]]
		else:
			# The trap bomb in the quick slot (the only piece that aims a ghost
			# outside build mode).
			rows = [
				["use_item", "Place"],
				["build_rotate", "Rotate"],
				["drop_item", "Drop"],
			]
			if _player.store_build != null and _player.store_build.can_open():
				rows.append(["toggle_build", InputHints.BUILD_GLYPH])
	elif drill != null and drill.is_previewing() and _drill_item != null:
		title = _drill_item.display_name
		tone = UITheme.GOOD if _drill_valid else UITheme.ERROR
		if _drill_valid:
			rows = [["Hold LMB", Loc.text("Plant", &"drill")]]
		else:
			rows = [["", "Aim at a lock plate"]]
	elif _player.is_pushing_cart():
		title = _player.cart.display_name
		rows = _player.cart.hint_rows(_player)
	elif _player.skate != null and _player.skate.is_riding():
		# On the board: only the way off (the riding keys are the walking keys).
		rows = _player.skate.hint_rows()
	elif _player.skate != null and _player.skate.board_in_hand() \
			and not (_player.carry != null and _player.carry.is_carrying()):
		# The board in hand: only the way on.
		rows = [["use_item", "Step on"]]
	else:
		rows = _held_hints()
		if _player.carry != null and _player.carry.is_carrying():
			title = _player.carry.hud_title()
		elif _player.slot_food() != null:
			title = _player.slot_food().display_name
		# Every place you may build (flat, garage, HQ, owned shop): one key.
		if _player.store_build != null and _player.store_build.can_open():
			rows.append(["toggle_build", InputHints.BUILD_GLYPH])
	InputHints.publish(&"hud", rows, title, tone)


func _held_hints() -> Array:
	if _player.carry != null and _player.carry.is_carrying():
		return _carry_hints()
	var rows: Array = []
	var focused = _player.interaction.focused if _player.interaction != null else null
	var printer := MoneyPrinterCatalog.printer_from_collider(focused) if is_instance_valid(focused) else null
	var item := ItemDB.get_item(_player.inventory.selected_item_id())
	# Food in the hand keeps RMB (Set down).
	if _quick_pickup_aimed() and _player.slot_food() == null:
		rows.append(["alt_use_item", "Pick up"])
	# A shopping cart under the crosshair: look inside, unload at the counter.
	rows.append_array(ShoppingCart.focus_rows(_player))
	# A printer on a rack: LMB collects the whole rack's cash, E takes it (the
	# world prompt). A drawn weapon keeps LMB.
	var collects := printer != null and CarryController.lmb_grabs(_player)
	# No amount: the printer's tooltip shows it (the hint never re-types).
	if collects and int(printer.call(&"rack_collectable")) > 0:
		rows.append(["use_item", "Collect"])
	if printer != null:
		rows.append(["interact", "Take printer"])
	if _player.is_weapon_holstered():
		var verb := "Draw" if item != null and (item.is_gun() or item.is_melee_weapon()) else "Take out"
		rows.append(["holster_weapon", Loc.verb_object(verb, item.display_name) if item != null else verb])
		return rows
	if collects:
		pass
	elif item == null:
		pass
	elif MoneyPrinterCatalog.is_printer(item.id):
		rows.append(["use_item", "Mount"])
	elif item.id == CanabisIds.SOIL:
		rows.append(["use_item", "Add soil"])
	elif item.id == CanabisIds.SEED:
		rows.append(["use_item", "Plant seed"])
	elif item.id == CanabisIds.JERRY:
		rows.append(["Hold LMB", "Water  %d%%" % int(round(CanabisActions.jerry_water(_player)))])
	elif item.is_gun():
		rows.append(["use_item", "Shoot"])
		rows.append(["reload", "Reload"])
	elif item.is_melee_weapon():
		rows.append(["use_item", "Swing"])
	elif item.is_armor():
		rows.append(["use_item", "Wear"])
	elif item.is_food():
		# Food or a drink in the hand: E puts one in the open microwave where
		# the ghost is green (RMB still does too), RMB sets one down anywhere
		# else, G throws one.
		rows.append(["use_item", "Drink" if item.is_drink() else "Eat"])
		var builder := _player.builder
		if _player.is_sitting():
			# Seated: nothing is set down or put inside from the seat.
			pass
		elif builder != null and builder.is_carried_preview() and builder.placement_valid:
			rows.append(["interact", "Put inside"])
		else:
			rows.append(["alt_use_item", "Set down"])
	var weapon := item != null and (item.is_gun() or item.is_melee_weapon())
	if item != null and not weapon:
		# Seated, G drops one instead of throwing it ([method Player.request_food_out]).
		rows.append(["drop_item", "Throw" if item.is_food() and not _player.is_sitting() else "Drop"])
	if _player.can_holster():
		rows.append(["holster_weapon", "Holster" if weapon else "Put away"])
	return rows


## Something in the hands: throw (LMB), place or mount (E), pocket small loot (RMB).
func _carry_hints() -> Array:
	var carry := _player.carry
	if carry.is_dragging_body():
		return [["drag_body", "Let go"]]
	if carry.is_holding_proxy():
		# A pan or pot out of the quick slot. E puts it on the burner where
		# the ghost is green (RMB still does too); RMB sets it down anywhere
		# else.
		var rows: Array = []
		if _player.builder != null and _player.builder.is_carried_preview() \
				and _player.builder.placement_valid:
			rows.append(["interact", "Put on burner"])
		else:
			rows.append(["alt_use_item", "Set down"])
		rows.append(["drop_item", "Throw"])
		if _player.can_holster():
			rows.append(["holster_weapon", "Put away"])
		return rows
	var rows: Array = [["use_item", "Throw"]]
	var builder := _player.builder
	var machine := carry.holding_item()
	if builder != null and builder.is_carried_preview() and builder.placement_valid:
		var build_id := _build_item.id if _build_item != null else &""
		if MoneyPrinterCatalog.is_printer(build_id):
			rows.append(["interact", "Mount"])
		elif KitchenCatalog.is_cookware(build_id):
			rows.append(["interact", "Put on burner"])
		else:
			rows.append(["interact", "Place"])
	elif carry.e_sets_down():
		# An E prompt under the crosshair (door, vendor) keeps E: its own
		# prompt says what it does.
		rows.append(["interact", "Place"])
	if carry.holds_shelf_stack():
		rows.append(["hotbar_prev", "Item count"])
	if carry.can_pocket_held():
		rows.append(["alt_use_item", "Pocket"])
	elif carry.can_put_back_held():
		rows.append(["alt_use_item", "Put back"])
	elif machine != null and not machine.is_pocketable():
		rows.append(["", "Hands only"])
	if machine != null and machine.is_placeable() and not BuildController.is_mountable(machine.id):
		rows.append(["toggle_build", InputHints.BUILD_GLYPH])
	return rows


## RMB would pick up the small gear under the crosshair
## ([method BuildController.try_quick_pickup]; same gates as the player's RMB).
func _quick_pickup_aimed() -> bool:
	var builder := _player.builder
	if builder == null or _player.is_in_vehicle() or _player.is_sitting():
		return false
	var drawn := _player.drawn_weapon()
	if drawn != null and drawn.is_gun():
		return false
	if CircuitNet.alt_would_unplug(_player):
		return false
	return builder.quick_pickup_target() != null or builder.quick_pocket_target() != null


# --------------------------------------------------------------------------
# Interaction
# --------------------------------------------------------------------------

func _on_focus_changed(target: Interactable, _text: String) -> void:
	_hints_dirty()
	if target == null:
		prompt.hide_prompt()


## A lock game (door pins, car wheel, ATM breach) is up.
func lock_game_open() -> bool:
	for id: StringName in LOCK_GAMES:
		var game := UIManager.find_window(id)
		if game != null and game.is_open:
			return true
	return false


## The badge has to follow the object, so its position is refreshed every frame
## rather than only when focus changes.
func _update_prompt() -> void:
	if _player == null:
		return
	if _death_recap_open() or _player.is_dead():
		if crosshair != null:
			crosshair.visible = false
		prompt.hide_prompt()
		return
	if _player.is_in_vehicle():
		crosshair.visible = false
		prompt.hide_prompt()
		return
	if _player.is_craft_view():
		crosshair.visible = false
		prompt.hide_prompt()
		return
	# The lock games are 3D rigs on the camera: the dot would sit on the lock.
	if lock_game_open():
		crosshair.visible = false
		prompt.hide_prompt()
		return
	crosshair.visible = true
	_apply_crosshair_dot()
	# Build mode has its own HUD (trim frame, basket, key hints): the world's
	# interaction prompts stay off until it is left.
	if _player.is_store_building():
		prompt.hide_prompt()
		return
	var target := _player.interaction.focused
	if target == null or not is_instance_valid(target):
		if not _track_socket_prompt():
			prompt.hide_prompt()
		return
	var anchor := _prompt_anchor(target)
	# Gas can out and a car in reach: the fill prompt replaces the car's own.
	var pour := GasCan.prompt_row(_player, target)
	if not pour.is_empty():
		prompt.set_hollow(false)
		prompt.track(_player.camera, anchor, pour["text"], pour["detail"], "", Color.WHITE,
			pour["extra"], pour["key"], target.get_instance_id())
		return
	var readout := _readout_of(target)
	prompt.set_hollow(target.marker_hollow)
	if readout != null and readout.has_method("readout_text"):
		var title := String(readout.call("readout_title")) \
			if readout.has_method("readout_title") else ""
		var extra := String(readout.call("readout_text"))
		var status := String(readout.call("status_text")) \
			if readout.has_method("status_text") else ""
		var status_color := UITheme.GOOD
		if readout.has_method("status_color"):
			status_color = readout.call("status_color") as Color
		if title.is_empty():
			prompt.track(_player.camera, anchor,
				String(readout.call("prompt_text", _player)), extra, "",
				Color.WHITE, "", _prompt_key(target), target.get_instance_id())
		else:
			prompt.track(_player.camera, anchor,
				String(readout.call("prompt_text", _player)),
				title, status, status_color, extra, _prompt_key(target),
				target.get_instance_id())
	else:
		prompt.track(_player.camera, anchor, target.get_prompt(_player),
			"", "", Color.WHITE, "", _prompt_key(target), target.get_instance_id())


## The furniture socket the crosshair is on (looking into an open cabinet,
## drawer, fridge or shelf), and the corner outlines on the free sockets
## round it. None while a window is up (the storage window shows the slots).
func _update_socket_aim() -> void:
	_socket_aim = {}
	var shown: StorageContainer = null
	if _player != null and is_instance_valid(_player) and UIManager.gameplay_has_focus() \
			and not _player.is_dead() and not _player.is_in_vehicle() and not _player.is_craft_view():
		_socket_aim = StorageSockets.aim(_player)
		if not _socket_aim.is_empty():
			shown = _socket_aim.get("container") as StorageContainer
	if shown == null and _socket_boxes == null:
		return
	if _socket_boxes == null or not is_instance_valid(_socket_boxes) \
			or (WorldRuntime.current != null and not WorldRuntime.current.is_ancestor_of(_socket_boxes)):
		if WorldRuntime.current == null or WorldRuntime.current.local_fx == null:
			return
		_socket_boxes = StorageSocketBoxes.new()
		WorldRuntime.current.local_fx.add_child(_socket_boxes)
	_socket_boxes.show_for(shown, _socket_aim.get("point", Vector3.INF))


## Nothing focused and free hands on an empty socket: corner brackets round
## it and [E] Place Item (opens the storage window). False when there is none.
func _track_socket_prompt() -> bool:
	if _socket_aim.is_empty() or not bool(_socket_aim.get("free", false)) \
			or _player.carry == null or _player.carry.is_carrying():
		return false
	var vol := _socket_aim.get("volume") as StorageVolume
	if vol == null or not is_instance_valid(vol):
		return false
	var socket := int(_socket_aim["socket"])
	prompt.set_hollow(false)
	prompt.track_box(_player.camera, StorageSockets.corners_of(vol, socket), "Place Item", "E",
		hash([vol.get_instance_id(), socket]))
	return true


## Socket the crosshair is on this frame, {} when none (for tests).
func socket_aim() -> Dictionary:
	return _socket_aim


func socket_boxes() -> StorageSocketBoxes:
	return _socket_boxes if is_instance_valid(_socket_boxes) else null


## The printer, pot or pump whose readout the badge shows for [param target], or
## null. Looked up once per target, not every frame.
func _readout_of(target: Interactable) -> Node:
	if target.get_instance_id() != _readout_for or (_has_readout and not is_instance_valid(_readout)):
		_readout_for = target.get_instance_id()
		var printer := MoneyPrinterCatalog.printer_from_collider(target)
		_readout = printer if printer != null else CanabisActions.pot_under(_player)
		if _readout == null:
			# The Recycler: what the item in hand would give.
			_readout = GarbageGrinder.from_collider(target)
		if _readout == null:
			# A water pump's port: how it runs and its tank, like a pot.
			_readout = CircuitNode.readout_host(target)
		_has_readout = _readout != null
	return _readout if _has_readout else null


func _prompt_key(target: Interactable) -> String:
	if target == null:
		return "E"
	return target.prompt_key_for(_player)


## The focus diamond sits on the middle of the usable volume; when that is
## behind the lens (a huge cabin box) it falls back to where the ray hit.
func _prompt_anchor(target: Interactable) -> Vector3:
	# On a moving body (an NPC, a car door), where it is drawn this frame.
	var fallback := target.marker_point() + PhysicsUtil.drawn_position(target) - target.global_position
	var ray := _player.interaction.ray if _player.interaction != null else null
	if ray == null or not ray.is_colliding():
		return fallback
	if _player.camera != null and not _player.camera.is_position_behind(fallback):
		return fallback
	return ray.get_collision_point() + Vector3.UP * 0.08


func _on_hold_progress(ratio: float) -> void:
	hold_bar.visible = ratio > 0.001
	hold_bar.value = ratio * 100.0


# --------------------------------------------------------------------------
# Build mode
# --------------------------------------------------------------------------

func _on_build_preview(item: ItemData, valid: bool) -> void:
	if item != _build_item or valid != _build_valid:
		_hints_dirty()
	_build_item = item
	_build_valid = valid


func _on_drill_preview(item: ItemData, valid: bool) -> void:
	if item != _drill_item or valid != _drill_valid:
		_hints_dirty()
	_drill_item = item
	_drill_valid = valid


# --------------------------------------------------------------------------
# Stats and economy
# --------------------------------------------------------------------------

func _on_stats_changed(hunger: float) -> void:
	hunger_bar.value = hunger
	_tint_bar(hunger_bar, hunger)
	if hunger_icon != null:
		hunger_icon.set_low(hunger <= LOW_HUNGER)


## Same marching stripes as the title-screen buttons.
func _apply_health_stripes() -> void:
	if health_bar == null:
		return
	var mat := ShaderMaterial.new()
	mat.shader = STRIPE_SHADER
	mat.set_shader_parameter(&"line_width", 0.10)
	mat.set_shader_parameter(&"spacing", 0.16)
	mat.set_shader_parameter(&"time_per_cycle", 16.0)
	mat.set_shader_parameter(&"stripe_tint", Color(0.75, 0.75, 0.8, 1.0))
	mat.set_shader_parameter(&"screen_space", true)
	mat.set_shader_parameter(&"angle_from_vertical", 15.0)
	health_bar.material = mat
	if not health_bar.resized.is_connected(_sync_health_stripe_size):
		health_bar.resized.connect(_sync_health_stripe_size)
	_sync_health_stripe_size()


func _sync_health_stripe_size() -> void:
	if health_bar == null:
		return
	var mat := health_bar.material as ShaderMaterial
	if mat == null:
		return
	mat.set_shader_parameter(&"panel_size", health_bar.size)


func _on_health_changed(current: float, maximum: float) -> void:
	if health_bar == null:
		return
	var cap := maxf(maximum, 1.0)
	var next := clampf(current, 0.0, cap)
	var dropped := next < health_bar.value - 0.05
	health_bar.max_value = cap
	health_bar.value = next
	if health_icon != null:
		health_icon.set_low(next > 0.0 and next <= cap * LOW_HEALTH_SHARE)
	health_bar.add_theme_stylebox_override("fill",
		UITheme.flat(UITheme.ERROR, UITheme.ERROR, 0, 0))
	if dropped:
		Juicy.punch(health_bar, 1.12, 0.22)
		_flash_hurt()


func _tint_bar(bar: ProgressBar, value: float) -> void:
	var color := UITheme.GOOD
	if value < 20.0:
		color = UITheme.ERROR
	elif value < 45.0:
		color = UITheme.WARN
	bar.add_theme_stylebox_override("fill", UITheme.flat(color, color, 0, 0))


func _on_money_changed(_amount: int) -> void:
	_refresh_economy()
	Sfx.play_ui(&"money", -20.0)


func _on_bank_changed() -> void:
	_refresh_economy()


func _on_tier_changed(_tier: int) -> void:
	_refresh_economy()


func _on_bill_paid(_index: int, _tier: int) -> void:
	# A new perk tier is an unlock: the top card, not a toast.
	_queue_banner("BILL PAID", "%s unlocked" % GameState.perks()["title"], {"milestone": true})


func _refresh_economy() -> void:
	if tier_label != null:
		tier_label.visible = false
		tier_label.text = ""


## WANTED (red) while the police are on the local player after a lethal
## crime, UNDER ARREST (yellow) after a non-lethal one, INVESTIGATING (blue)
## while they only search ([method PoliceChaseDirector.wanted_status]).
func _show_wanted_status(status: StringName) -> void:
	if status == _wanted_shown:
		return
	_wanted_shown = status
	var tint := wanted_tint(status)
	if _wanted_marks != null:
		_wanted_marks.color = WANTED_RED if status == &"wanted" else tint
		_wanted_marks.queue_redraw()
	if wanted_label == null:
		return
	match status:
		&"investigating":
			wanted_label.text = "INVESTIGATING"
		&"arrest":
			# TRANSLATORS: HUD state while the police chase the player to handcuff him (a non-lethal crime; no shooting).
			wanted_label.text = "UNDER ARREST"
		_:
			wanted_label.text = "WANTED"
	wanted_label.add_theme_color_override(&"font_color", tint)
	var px := WANTED_FONT
	var font := wanted_label.get_theme_font(&"font")
	var room := wanted_meter.size.x - 12.0 if wanted_meter != null else 160.0
	while font != null and px > 12 and font.get_string_size(wanted_label.text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, px).x > room:
		px -= 1
	wanted_label.add_theme_font_size_override(&"font_size", px)


## Label colour for a [method PoliceChaseDirector.wanted_status] value.
static func wanted_tint(status: StringName) -> Color:
	match status:
		&"investigating":
			return INVESTIGATING_TEXT
		&"arrest":
			return ARREST_TEXT
	return WANTED_TEXT


## WANTED scales up into place and its red brackets close in round it.
func _pop_wanted() -> void:
	if _wanted_tween != null and _wanted_tween.is_valid():
		_wanted_tween.kill()
	wanted_meter.pivot_offset = wanted_meter.size * 0.5
	wanted_meter.scale = Vector2(0.4, 0.4)
	wanted_meter.modulate.a = 0.0
	_wanted_tween = create_tween().set_parallel(true)
	_wanted_tween.tween_property(wanted_meter, ^"scale", Vector2.ONE, 0.32)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_wanted_tween.tween_property(wanted_meter, ^"modulate:a", 1.0, 0.12)
	if _wanted_marks != null:
		_wanted_marks.show_at(0.0)
		_wanted_marks.animate(1.0)


func _update_police_hud() -> void:
	if _death_recap_open():
		if wanted_meter != null:
			wanted_meter.visible = false
		_update_cuff_meter(0.0)
		return
	if wanted_meter == null:
		return
	var heat := 0.0
	var cuff := 0.0
	var status := &""
	var local := UIManager.local_player as Player
	if local != null and local.is_dead():
		heat = 0.0
	elif is_inside_tree():
		for node: Node in get_tree().get_nodes_in_group(CHASE_GROUP):
			if node.has_method("wanted_heat"):
				heat = maxf(heat, float(node.call("wanted_heat", local)))
			if node.has_method(&"cuff_progress"):
				cuff = maxf(cuff, float(node.call(&"cuff_progress", local)))
			if node.has_method(&"wanted_status") and status != &"wanted":
				var s := StringName(node.call(&"wanted_status", local))
				if s != &"":
					status = s
	_update_cuff_meter(cuff if heat > 0.02 else 0.0)
	var wanted := heat > 0.02
	if wanted and status == &"":
		status = &"wanted"
	var was := _wanted_shown
	if wanted:
		_show_wanted_status(status)
	if wanted_meter.visible != wanted:
		wanted_meter.visible = wanted
		if wanted:
			_pop_wanted()
			Sfx.play_ui(&"destroy", -18.0)
	elif wanted and was != status and status != &"investigating":
		# Spotted again (or UNDER ARREST gone WANTED): the meter pops again.
		_pop_wanted()
	if wanted and wanted_fill != null:
		wanted_fill.anchor_right = clampf(heat, 0.0, 1.0)
		wanted_fill.offset_right = -1.0
		var tint := wanted_tint(status)
		wanted_fill.color = tint.lerp(tint.darkened(0.4), 1.0 - heat)


## GETTING HANDCUFFED under the crosshair: a label over a yellow meter.
func _build_cuff_meter() -> void:
	_cuff_box = Control.new()
	_cuff_box.name = "CuffMeter"
	_cuff_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cuff_box.anchor_left = 0.5
	_cuff_box.anchor_right = 0.5
	_cuff_box.anchor_top = 0.5
	_cuff_box.anchor_bottom = 0.5
	_cuff_box.offset_left = -CUFF_W * 0.5
	_cuff_box.offset_right = CUFF_W * 0.5
	_cuff_box.offset_top = CUFF_Y
	_cuff_box.offset_bottom = CUFF_Y + 40.0
	_cuff_box.visible = false
	add_child(_cuff_box)
	var label := Label.new()
	label.name = "Label"
	# TRANSLATORS: HUD line over a meter while a police officer handcuffs the player (fills in 3 s; run to break free).
	label.text = "GETTING HANDCUFFED"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.anchor_right = 1.0
	label.offset_bottom = 22.0
	UITheme.apply_label(label, true)
	label.add_theme_color_override(&"font_color", ARREST_TEXT)
	label.add_theme_color_override(&"font_outline_color", Color(0.04, 0.03, 0.0, 1.0))
	label.add_theme_constant_override(&"outline_size", 6)
	label.add_theme_font_size_override(&"font_size", 18)
	_cuff_box.add_child(label)
	var track := ColorRect.new()
	track.name = "Track"
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.color = Color(0.04, 0.04, 0.05, 0.92)
	track.anchor_right = 1.0
	track.offset_top = 26.0
	track.offset_bottom = 36.0
	_cuff_box.add_child(track)
	_cuff_fill = ColorRect.new()
	_cuff_fill.name = "Fill"
	_cuff_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cuff_fill.color = ARREST_TEXT
	_cuff_fill.offset_left = 1.0
	_cuff_fill.offset_top = 1.0
	_cuff_fill.anchor_bottom = 1.0
	_cuff_fill.offset_bottom = -1.0
	track.add_child(_cuff_fill)


## [param target]: the replicated cuff meter (0 hides it). Between the host's
## updates the bar runs on at the real fill rate, so it fills smoothly.
func _update_cuff_meter(target: float) -> void:
	if _cuff_box == null:
		return
	target = clampf(target, 0.0, 1.0)
	if target <= 0.0:
		_cuff_shown = 0.0
	elif absf(target - _cuff_shown) > 0.25:
		_cuff_shown = target
	else:
		var step := get_process_delta_time() / maxf(PoliceChaseDirector.CUFF_SECONDS, 0.05)
		_cuff_shown = move_toward(_cuff_shown, target, step * 1.5)
	var on := _cuff_shown > 0.001
	if _cuff_box.visible != on:
		_cuff_box.visible = on
	if on and _cuff_fill != null:
		var track := _cuff_fill.get_parent() as Control
		var w := track.size.x if track != null and track.size.x > 2.0 else CUFF_W
		_cuff_fill.offset_right = 1.0 + maxf(0.0, (w - 2.0) * _cuff_shown)
