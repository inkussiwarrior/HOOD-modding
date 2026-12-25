class_name TrapBomb
extends StaticBody3D

## Wall trap (item `trap_bomb`). Goes up with the build ghost on any wall,
## anywhere ([member ItemData.place_anywhere], [member ItemData.wall_only]).
## It arms [member ItemData.fuse_seconds] after it is placed (a tick, then the
## LED blinks); after that the first living player or NPC to touch its
## trigger volume sets it off through the grenade's blast
## ([method WorldRuntime.detonate]: same damage falloff, lethal core, effects,
## sound and friendly-fire rule) using the item's damage, radius and knockback.
##
## Server-authoritative: only the host watches the trigger and detonates; the
## blast and the despawn replicate through the usual paths. Every peer runs
## its own arming countdown for the LED.
##
## A bullet that hits the charge sets it off, armed or not
## ([method server_shot], from [Projectile]), and any blast that reaches it
## sets it off a beat later ([method server_chain], from
## [method ExplosionFx.apply_area]), so a row of traps ripples. Each trap goes
## off once ([member _spent]), so chains always end. Missions use
## [method server_detonate] and [method server_disarm].
##
## Who sets it off: NPCs always. The owner never (they can walk past their own
## trap, and E takes it back off the wall). Other players only with
## [member Net.friendly_fire] on; with it off crewmates walk past it and the
## blast spares them anyway. The owner is saved as an account id, so it
## survives a reload.

const ITEM := &"trap_bomb"
const GROUP := &"trap_bomb"
## Reach of the touch trigger around the charge (m).
const TRIGGER_RADIUS := 0.8
const TRIGGER_MASK := 2 | 4   # Player + NPC
## The blast centre sits this far off the wall.
const BLAST_OFFSET := 0.12
const LED_ARMED := Color(1.0, 0.12, 0.08)
const LED_SAFE := Color(0.25, 0.9, 0.3)

var _item: ItemData
var _owner_account := ""
var _arm_left := 2.5
var _armed := false
var _spent := false
var _led: MeshInstance3D
var _trigger: Area3D
var _blink: Tween


func _ready() -> void:
	# The build ghost instances this scene for its look only.
	if get_parent() != null and get_parent().has_meta(&"build_ghost"):
		return
	add_to_group(GROUP)
	collision_layer = 16
	collision_mask = 0
	_item = ItemDB.get_item(ITEM)
	if _item != null:
		_arm_left = _item.fuse_seconds
	_led = get_node_or_null(^"Led") as MeshInstance3D
	_set_led(LED_SAFE, 0.8)
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))
	if _owner_account == "":
		_owner_account = SaveGame.account_id_for(int(get_meta(&"placed_by", NetUtil.SERVER_ID)))
	_build_interactable()


func is_armed() -> bool:
	return _armed


## True once it went off, was disarmed or taken down (it is on its way out).
func is_spent() -> bool:
	return _spent


func owner_account() -> String:
	return _owner_account


func _physics_process(delta: float) -> void:
	if _armed or _spent:
		set_physics_process(false)
		return
	_arm_left -= delta
	if _arm_left > 0.0:
		return
	_arm()


func _arm() -> void:
	_armed = true
	set_physics_process(false)
	Sfx.play_at(&"grenade_tick", self, -6.0, 1.3, 14.0, 2.5)
	_blink = create_tween().set_loops()
	_blink.tween_callback(_set_led.bind(LED_ARMED, 2.6))
	_blink.tween_interval(0.12)
	_blink.tween_callback(_set_led.bind(LED_ARMED, 0.0))
	_blink.tween_interval(0.9)
	if NetUtil.is_server(self):
		# Built now, not in _ready: the place pop scales the trap, and Jolt
		# can't scale a sphere unevenly.
		_build_trigger()
		_trigger.monitoring = true
		# Someone already standing on it when it arms.
		await get_tree().physics_frame
		await get_tree().physics_frame
		if is_instance_valid(_trigger) and _trigger.monitoring:
			for body: Node3D in _trigger.get_overlapping_bodies():
				_on_body_entered(body)


func _build_trigger() -> void:
	_trigger = Area3D.new()
	_trigger.name = "Trigger"
	_trigger.collision_layer = 0
	_trigger.collision_mask = TRIGGER_MASK
	_trigger.monitorable = false
	_trigger.monitoring = false
	var shape := CollisionShape3D.new()
	var ball := SphereShape3D.new()
	ball.radius = TRIGGER_RADIUS
	shape.shape = ball
	shape.position = Vector3(0.0, TRIGGER_RADIUS * 0.6, 0.0)
	_trigger.add_child(shape)
	add_child(_trigger)
	_trigger.body_entered.connect(_on_body_entered)


## Server: does [param body] set the trap off?
func sets_off(body: Node) -> bool:
	var victim := Damage.victim_of(body)
	if victim is Npc:
		return not (victim as Npc).is_dead()
	if victim is Player:
		var player := victim as Player
		if player.is_dead() or _is_owner(player):
			return false
		return Net.friendly_fire
	return false


func _on_body_entered(body: Node) -> void:
	if _spent or not _armed or not NetUtil.is_server(self):
		return
	if sets_off(body):
		detonate()


## Server: set it off now (shot, chained, or a mission script). Same blast as
## being walked into; armed or not.
func server_detonate() -> void:
	detonate()


## Server: another blast reached it; it goes off after [param delay] seconds.
func server_chain(delay: float) -> void:
	if _spent or not NetUtil.is_server(self) or not is_inside_tree():
		return
	get_tree().create_timer(maxf(delay, 0.0)).timeout.connect(detonate)


## Server: a bullet hit the charge.
func server_shot(_shooter_peer: int = 0) -> void:
	detonate()


## Server: the charge comes off safely, no blast (a defused bomb). Nobody
## gets it back. False when it already went off or is going.
func server_disarm() -> bool:
	if _spent or not NetUtil.is_server(self):
		return false
	_spent = true
	if _trigger != null:
		_trigger.set_deferred(&"monitoring", false)
	WorldRuntime.despawn_placed(self)
	return true


## Server: the grenade's blast on the trap's spot, then it is gone.
func detonate() -> void:
	if _spent or not NetUtil.is_server(self):
		return
	_spent = true
	if _trigger != null:
		_trigger.set_deferred(&"monitoring", false)
	var damage := _item.damage if _item != null else 90.0
	var radius := _item.blast_radius if _item != null and _item.blast_radius > 0.2 else 4.0
	var knockback := _item.knockback if _item != null else 16.0
	WorldRuntime.detonate(global_position + global_basis.y * BLAST_OFFSET, damage, radius,
		knockback, _owner_peer())
	WorldRuntime.despawn_placed(self)


## The owner's peer while they are connected. Offline, the host stands in so
## the friendly-fire rule still spares the rest of the crew.
func _owner_peer() -> int:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and _is_owner(player):
			return player.peer_id
	return NetUtil.SERVER_ID


func _is_owner(player: Player) -> bool:
	return player != null and _owner_account != "" \
		and SaveGame.account_id_for(player.peer_id) == _owner_account


func _build_interactable() -> void:
	var area := Interactable.new()
	area.name = "Interactable"
	area.display_name = _item.display_name if _item != null else "Trap Bomb"
	area.verb = "Take down"
	area.max_distance = 2.4
	area.visual_root_path = ^".."
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.32, 0.18, 0.26)
	shape.shape = box
	shape.position = Vector3(0.0, 0.06, 0.0)
	area.add_child(shape)
	add_child(area)
	area.prompt_provider = _prompt
	area.interacted.connect(_on_interacted)


func _prompt(player: Node) -> String:
	if player is Player and int(get_meta(&"placed_by", 0)) == (player as Player).peer_id:
		return "Take down your trap"
	return "Trap bomb%s" % ("  ·  armed" if _armed else "")


## Server: the owner takes the trap back into the bag.
func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null or _spent or not NetUtil.is_server(self):
		return
	if not _is_owner(p):
		_tell(p, "Not your trap. Don't touch it.")
		return
	# A full bag leaves the trap armed where it is ("Pockets full."); it used
	# to drop loose at the player's feet.
	if p.inventory == null or p.inventory.space_for(ITEM, 1) < 1:
		_tell(p, "Pockets full.")
		return
	if p.inventory.add(ITEM, 1) > 0:
		_tell(p, "Pockets full.")
		return
	_spent = true
	WorldRuntime.despawn_placed(self)


func _tell(player: Player, text: String) -> void:
	if player.is_local:
		UIManager.toast(text, UIManager.ToastKind.WARN, 1.6)
	elif multiplayer.has_multiplayer_peer():
		_rpc_tell.rpc_id(player.peer_id, text)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_tell(text: String) -> void:
	if NetUtil.from_server(self):
		UIManager.toast(text, UIManager.ToastKind.WARN, 1.6)


func _set_led(color: Color, energy: float) -> void:
	if _led == null:
		return
	var mat := _led.material_override as StandardMaterial3D
	if mat == null:
		mat = StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_led.material_override = mat
	mat.albedo_color = color.darkened(0.6 if energy <= 0.0 else 0.0)
	mat.emission_enabled = energy > 0.0
	mat.emission = color
	mat.emission_energy_multiplier = energy


func to_save_state() -> Dictionary:
	return {"owner": _owner_account}


func apply_save_state(data: Variant) -> void:
	if typeof(data) == TYPE_DICTIONARY:
		_owner_account = String((data as Dictionary).get("owner", _owner_account))
