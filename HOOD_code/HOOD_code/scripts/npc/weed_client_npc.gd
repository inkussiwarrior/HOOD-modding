class_name WeedClientNpc
extends Npc

## One of Bones's buyers, standing on a `weed_client` socket for the length
## of a scheduled meet. Spawned and cleaned up by [WeedDeals] — nothing else
## should create these.
##
## The only thing they do is take the jars the phone agreed on, at the
## quoted price each.
## After the hand-off they walk off the navmesh and despawn a few seconds
## later, so the street does not pop empty.

const OPT_HAND_OVER := &"weed_deal_hand_over"
const LEAVE_SPEED := 1.7
const LEAVE_RADIUS := 18.0

var client_id: StringName = &""

var _leaving := false
var _leave_dest := Vector3.ZERO
var _leave_ttl: float = 0.0


## Spawned by a job: the floor guard watches it ([member Npc.floor_guarded]),
## like a crew, so it never stays fallen through the map.
func _init() -> void:
	floor_guarded = true


## Before the body enters the tree (the spawn payload), so the archetype row's
## stand-in model never replaces the texted buyer's own look.
func set_client(id: StringName) -> void:
	client_id = id
	var look := WeedClients.model_path(id)
	if not look.is_empty():
		model_override = look
	if is_inside_tree():
		_apply_client()


func _apply_client() -> void:
	if client_id == &"" or not WeedClients.has_client(client_id):
		return
	display_name = WeedClients.display_name(client_id)
	storage_label = "%s's pockets" % display_name
	if name_tag != null:
		name_tag.text = display_name
	if interactable != null:
		interactable.display_name = display_name
		interactable.refresh_visuals()
	_refresh_living_interactable()


func _apply_archetype() -> void:
	super._apply_archetype()
	_apply_client()


func can_talk() -> bool:
	return not _leaving and health > 0.0


## Host-only. Unpin, pick a walkable point, and fade out after a few seconds.
func begin_leave() -> void:
	if _leaving or not NetUtil.is_server(self):
		return
	_leaving = true
	pinned = false
	wander_radius = LEAVE_RADIUS
	walk_speed = LEAVE_SPEED
	home_position = global_position
	_leave_ttl = randf_range(5.5, 9.0)
	_leave_dest = _pick_leave_point()
	_close_talk()
	_refresh_living_interactable()


func _pick_leave_point() -> Vector3:
	var dest := NpcNav.random_reachable_point(global_position, LEAVE_RADIUS,
		global_position, 7.0, 10)
	if dest != Vector3.INF:
		return dest
	var angle := randf() * TAU
	var dist := randf_range(8.0, LEAVE_RADIUS)
	var guess := global_position + Vector3(cos(angle) * dist, 0.0, sin(angle) * dist)
	return NpcNav.closest_point(guess)


func _simulate(delta: float) -> void:
	if not _leaving:
		super._simulate(delta)
		return
	_leave_ttl -= delta
	if _leave_ttl <= 0.0:
		queue_free()
		return
	if not is_on_floor():
		velocity.y -= _gravity * delta
	else:
		velocity.y = 0.0
	if ped_walk_toward(_leave_dest, delta, LEAVE_SPEED):
		_leave_dest = _pick_leave_point()
	_state = 1
	nav.move(delta)
	net_position = global_position
	net_yaw = world_yaw()
	net_state = _state


func _open_dialogue(player: Player) -> void:
	_present_to(player.peer_id, _open_line(), _deal_options(player))


func _handle_option(option_id: StringName, peer: int) -> void:
	if option_id != OPT_HAND_OVER:
		super._handle_option(option_id, peer)
		return
	var player := NetUtil.player_for_peer(peer)
	if player == null:
		return
	if not NetUtil.is_server(self):
		return
	if WeedDeals.server_complete(player):
		say_line("Pleasure. Don't text me for a while.")
		return
	var jars := WeedDeals.deal_jars()
	var short := "You're empty. Come back with a jar." if jars <= 1 \
		else Loc.plural("You're short. Come back with %d jar.",
			"You're short. Come back with %d jars.", jars) % jars
	_present_to(peer, short, _deal_options(player))


func _open_line() -> String:
	if WeedDeals == null or not WeedDeals.has_deal() or _leaving:
		return "Wrong person. Keep walking."
	var jars := WeedDeals.deal_jars()
	if jars <= 1:
		return "%s. Quiet street, quick hands. %s for the jar." % [
			WeedClients.blurb(client_id), GameState.format_money(WeedDeals.deal_price())]
	return Loc.plural("%s. Quiet street, quick hands. %d jar, %s.",
		"%s. Quiet street, quick hands. %d jars, %s.", jars) % [
		WeedClients.blurb(client_id), jars, GameState.format_money(WeedDeals.deal_total())]


func _deal_options(player: Player) -> Array:
	var rows: Array = []
	var jars := WeedDeals.deal_jars()
	var have := player != null and player.inventory != null \
		and player.inventory.count_of(WeedDeals.JAR_ITEM) >= jars
	if WeedDeals.has_deal() and have and not _leaving:
		var pay := GameState.format_money(WeedDeals.deal_total())
		rows.append({
			"id": OPT_HAND_OVER,
			"label": "Hand over a jar  (%s)" % pay if jars <= 1 \
				else Loc.plural("Hand over %d jar  (%s)", "Hand over %d jars  (%s)", jars) % [jars, pay],
			"mark": true,
		})
	rows.append({"id": &"leave", "label": "Leave"})
	return rows


func _can_spot_guns() -> bool:
	return false
