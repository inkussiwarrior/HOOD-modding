class_name Interactable
extends Area3D

## Anything the player can look at and press E on.
##
## Put this on an Area3D sitting on physics layer 4 ("Interactable"). Give it a
## CollisionShape3D covering the usable volume. Subclass it and override
## [method _perform] to add behaviour, or just connect to [signal interacted].
##
## Execution is always server-side: clients send a request, the server checks
## range and runs the effect.

signal interacted(player: Node)
signal focus_changed(focused: bool)
signal hold_ratio_changed(ratio: float)

@export_group("Prompt")
@export var display_name: String = "Object"
## msgctxt of [member display_name] when the name is also another word
## ("Drawer" for one tray, not the chest; "Door" the bouncer). Its scene or
## code line carries the same `# MSGCTXT:` for the extractor.
@export var name_context: StringName = &""
@export var verb: String = "Use"
@export var enabled: bool = true
## Higher values win when several usable volumes sit on the same look ray.
## Vehicle cabin volumes stay at 0 so a sliding door or trunk can take focus.
@export var interact_priority: int = 0
## If set, the local player opens this UIManager window the moment they press E.
## Gameplay effects still go through the server; the menu itself must not wait.
@export var opens_window: StringName = &""
## Metres from the player's camera. The ray itself is a bit longer.
@export var max_distance: float = 2.8
## Seconds the key must be held. 0 means a single press.
@export var hold_time: float = 0.0
## Metres added to the height of the focus diamond (and the tooltip above it).
## Negative lowers it.
@export var prompt_height_offset: float = 0.0
## Key shown in the world badge. `"E"` is the interact key. Use `"LMB"` for
## look-targets that are used with the mouse instead of E.
@export var prompt_key: String = "E"
## Focus diamond drawn hollow: loose things that can only be held in the
## hands, never pocketed (money printers, money bags, clutter, unpaid goods).
@export var marker_hollow: bool = false

@export_group("Feedback")
@export var sound_on_interact: StringName = &"ui_click"
## Volume of [member sound_on_interact] and its close-range cap
## ([method Sfx.play_at]).
@export var sound_db: float = -8.0
@export var sound_max_db: float = 3.0
## Scale punch on use. Turn off for things that already animate (doors).
@export var punch_on_interact: bool = true
## Node that pops on use. Point this at ".." when the Interactable is a child
## of the prop's visual root.
@export var visual_root_path: NodePath = ^"."

## Length of the use punch ([method pop]), seconds.
const POP_SECONDS := 0.3

var _focused := false
var _hold_ratio := 0.0
## Negative until measured; props build their shapes at different times.
var _anchor_height: float = -1.0
## Optional: func(player) -> String. Used by devices whose prompt changes live.
var prompt_provider: Callable
## Optional: func(player) -> bool. True while the prompt is only a reason
## (locked, needs a tool, not yours): [method prompt_key_for] then shows no key.
var info_provider: Callable
## Optional: func(player) -> bool. False keeps this volume out of the aim and
## refuses its use on the server, like [member enabled] but per player (a car
## door the player is not standing at). Read by the base [method can_interact].
var usable_check: Callable
## Optional: func(player) -> bool. False skips opening [member opens_window]
## on this press (the E does something else, like the Recycler taking a
## carried trash bag).
var window_gate: Callable
## Extra metres the server allows on top of [member max_distance]. For volumes
## that move differently on each peer, like a ragdoll corpse.
var server_reach_slack: float = 0.0
## A door or drawer front of furniture storage (cabinets, drawers, fridges,
## the microwave). A look that enters one of its piece's open shelves or
## trays before it meets this volume is a look into that storage, not at
## this front ([method InteractionController._drop_fronts_behind_storage]).
var yields_to_storage := false
## A person's talk / search volume (NPCs). A loose item ([ItemPickup]) the
## look also reaches wins over it, wherever on the look the item sits, so a
## stack dropped at a vendor's feet or inside his volume can still be
## pocketed ([method InteractionController._aim_interactable]). Aim at the
## person with nothing loose on the line to talk.
var yields_to_pickups := false


func _ready() -> void:
	collision_layer = 8      # layer 4: Interactable
	collision_mask = 0
	monitoring = false
	monitorable = true
	input_ray_pickable = false
	add_to_group(&"interactable")


func visual_root() -> Node3D:
	var node := get_node_or_null(visual_root_path) as Node3D
	return node if node != null else self


## Kept for callers that rebuild visuals at runtime. Focus is shown by the
## HUD diamond now ([WorldPrompt]), so there is nothing to rescan; only the
## cached badge height is reset.
func refresh_visuals() -> void:
	_anchor_height = -1.0


# --------------------------------------------------------------------------
# Overridable surface
# --------------------------------------------------------------------------

## Text shown in the HUD. Override for dynamic prompts. The name translates
## with [member name_context].
func get_prompt(_player: Node) -> String:
	if prompt_provider.is_valid():
		return String(prompt_provider.call(_player))
	return Loc.verb_object(verb, display_name, name_context)


## The key the tooltip shows for [param player]: none while [member info_provider]
## says the prompt only explains why nothing can be done (locked, needs a tool,
## not yours), so a reason never leads with a key that does nothing.
func prompt_key_for(player: Node) -> String:
	if info_provider.is_valid() and bool(info_provider.call(player)):
		return ""
	return prompt_key


## Return false to grey out / hide the prompt for this player.
func can_interact(_player: Node) -> bool:
	if not enabled:
		return false
	return not usable_check.is_valid() or bool(usable_check.call(_player))


func uses_interact_key() -> bool:
	return prompt_key.strip_edges().to_upper() == "E"


func is_door_like() -> bool:
	if display_name.to_lower().contains("door"):
		return true
	var node: Node = self
	while node != null:
		var script: Script = node.get_script()
		if script != null and String(script.resource_path).get_file() == "swing_door.gd":
			return true
		node = node.get_parent()
	return false


## Server-side effect. Override this in subclasses.
func _perform(_player: Node) -> void:
	pass


## Instant local feedback (menus, toasts). Safe to call on the owning client
## before the server has acknowledged the interact.
func activate_local(_player: Node) -> void:
	var host := get_parent()
	if host != null and host.has_method("activate_local"):
		host.call("activate_local", _player)
	if opens_window == &"" or (window_gate.is_valid() and not bool(window_gate.call(_player))):
		return
	var window := UIManager.find_window(opens_window)
	if window == null:
		UIManager.toast("Nothing to open.", UIManager.ToastKind.WARN)
		return
	if window.has_method("bind_station"):
		window.call("bind_station", self)
	elif window.has_method("bind_container"):
		window.call("bind_container", self)
	elif window.has_method("bind_rack"):
		window.call("bind_rack", self)
	elif window.has_method("bind_box"):
		window.call("bind_box", self)
	else:
		window.set("station_path", host.get_path() if host != null else get_path())
	UIManager.open(opens_window)


# --------------------------------------------------------------------------
# Entry points
# --------------------------------------------------------------------------

## Called on the server only.
func server_interact(player: Node) -> void:
	if not can_interact(player):
		return
	_perform(player)
	interacted.emit(player)
	NetUtil.rpc_held(self, &"_play_feedback")


@rpc("authority", "call_local", "reliable")
func _play_feedback() -> void:
	if sound_on_interact != &"":
		Sfx.play_at(sound_on_interact, self, sound_db, 1.0, 25.0, 4.0, sound_max_db)
	if punch_on_interact:
		pop()


## Plays the use punch on [method visual_root]. Props that gate their own use
## (a water cooler's sip cooldown) turn [member punch_on_interact] off and call
## this once per real use on every peer instead. Always starts from and returns
## to the rest scale: a punch still running is replaced, never stacked.
func pop() -> void:
	var target := visual_root()
	if target == null or target == self:
		return
	var base := PlacementFx.pop_rest(target)
	var t := PlacementFx.start_pop(target)
	if target.is_physics_interpolated_and_enabled():
		# A body drawn interpolated (a prop, a door panel): pop on the tick.
		t.set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	t.tween_property(target, ^"scale", base * 1.04, 0.06)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(target, ^"scale", base, POP_SECONDS - 0.06)\
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)


## Called locally by whichever player is looking at this.
func set_focused(value: bool) -> void:
	if _focused == value:
		return
	_focused = value
	focus_changed.emit(value)


## Called locally when this enters or leaves the local player's reach.
func set_nearby(_value: bool) -> void:
	pass


func is_focused() -> bool:
	return _focused


## 0..1 of the E hold on this peer (only the player holding sees it rise).
func hold_ratio() -> float:
	return _hold_ratio


func set_hold_ratio(ratio: float) -> void:
	var next := clampf(ratio, 0.0, 1.0)
	if is_equal_approx(_hold_ratio, next):
		return
	_hold_ratio = next
	hold_ratio_changed.emit(next)


## Where the floating "[E]" badge should sit, in world space. Override when a
## prop wants the label somewhere other than just above its usable volume.
func prompt_anchor() -> Vector3:
	if _anchor_height < 0.0:
		_anchor_height = _measure_anchor_height()
	return global_position + Vector3.UP * (_anchor_height + prompt_height_offset)


## Where the focus diamond sits: the middle of the usable volume, nudged by
## [member prompt_height_offset]. The tooltip is drawn just above it on screen.
func marker_point() -> Vector3:
	for child: Node in get_children():
		var col := child as CollisionShape3D
		if col != null and col.shape != null and not col.disabled:
			return col.global_position + Vector3.UP * prompt_height_offset
	return global_position + Vector3.UP * prompt_height_offset


## Middle of the usable shape nearest [param near] (no prompt offset): the far
## end of the interact line of sight ([method InteractionController.line_of_sight]).
func core_point(near: Vector3) -> Vector3:
	var col := core_shape(near)
	return col.global_position if col != null else global_position


## The enabled usable shape whose middle is nearest [param near], or null.
func core_shape(near: Vector3) -> CollisionShape3D:
	var best: CollisionShape3D = null
	var best_d := INF
	for child: Node in get_children():
		var col := child as CollisionShape3D
		if col == null or col.shape == null or col.disabled:
			continue
		var d := near.distance_squared_to(col.global_position)
		if d < best_d:
			best_d = d
			best = col
	return best


## True when [param point] lies in one of the usable shapes grown by
## [param slack] (shape bounds, so rounded shapes count as their box).
func volume_holds(point: Vector3, slack: float) -> bool:
	for child: Node in get_children():
		var col := child as CollisionShape3D
		if col == null or col.shape == null or col.disabled:
			continue
		var box := col.shape.get_debug_mesh().get_aabb().grow(slack)
		if box.has_point(col.global_transform.affine_inverse() * point):
			return true
	return false


## Distance used for both the local prompt and the server range check.
## Large volumes (car cabins) have their origin far from the surface you look at.
func reach_distance(from: Vector3) -> float:
	var best := from.distance_to(global_position)
	for child: Node in get_children():
		var col := child as CollisionShape3D
		if col == null or col.shape == null:
			continue
		best = minf(best, from.distance_to(col.global_position))
	return best


func _measure_anchor_height() -> float:
	const PADDING := 0.25
	for child: Node in get_children():
		var col := child as CollisionShape3D
		if col == null or col.shape == null:
			continue
		var half := 0.5
		var shape := col.shape
		if shape is BoxShape3D:
			half = (shape as BoxShape3D).size.y * 0.5
		elif shape is SphereShape3D:
			half = (shape as SphereShape3D).radius
		elif shape is CapsuleShape3D:
			half = (shape as CapsuleShape3D).height * 0.5
		elif shape is CylinderShape3D:
			half = (shape as CylinderShape3D).height * 0.5
		return col.position.y + half + PADDING
	return 1.0 + PADDING
