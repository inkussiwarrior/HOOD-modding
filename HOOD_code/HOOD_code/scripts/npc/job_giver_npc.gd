class_name JobGiverNpc
extends Npc

## The person a jobs.n3t job is picked up from, standing on a `job_giver`
## socket while the active job's first step is "Meet ...". Spawned and
## dismissed by [Jobs]. They give a one-line brief and, on "Got it", hand
## over the job's items (lockpicks, packs...) and send the crew to work.
## Afterwards they walk off the navmesh and despawn, like a weed client.
## When the work is done one stands there again (the job's `payday` step):
## "Take the money" pays the job out ([method Jobs.server_talked]).
##
## A map-placed giver sets [member serves] instead (Lenny, the Hitman
## Contract broker in the black market): he never leaves, and he briefs
## any player whose job of that template is on its talk step.

const OPT_TAKE := &"job_giver_take"
const LEAVE_SPEED := 1.7
const LEAVE_RADIUS := 18.0
## Placed givers join this group, so [Jobs] can find the one for a template.
const FIXED_GROUP := &"job_giver_fixed"

## Template id this placed giver hands out ([constant JobsCatalog.TEMPLATES]
## row with `giver.fixed`). Empty on spawned givers.
@export var serves: StringName = &""

var giver_name := ""
## The job's [CharacterLook] JSON from the spawn payload's `giver_look`
## ([method Jobs.giver_body]); "" keeps the rig's default look.
var giver_look := ""


## Spawned by a job: the floor guard watches it ([member Npc.floor_guarded]),
## like a crew, so it never stays fallen through the map.
func _init() -> void:
	floor_guarded = true


func _ready() -> void:
	super._ready()
	if serves != &"":
		add_to_group(FIXED_GROUP)

var _leaving := false
var _leave_dest := Vector3.ZERO
var _leave_ttl: float = 0.0


## Every peer: the spawn payload's `job_uid` and `job_step` name the phone
## job and the step (brief or pay) this giver stands for, so a client can pin
## them where they really stand ([method Jobs.step_person]) and never on the
## brief's giver still walking off; the host's `job_key` meta stays host-only.
## `giver_look` is the job's look: the same face and colours on every
## giver of that job, on every peer.
func apply_spawn_extra(data: Dictionary) -> void:
	if int(data.get("job_uid", 0)) > 0:
		set_meta(&"job_uid", int(data["job_uid"]))
		set_meta(&"job_step", int(data.get("job_step", -1)))
	giver_look = String(data.get("giver_look", ""))
	if is_node_ready():
		_apply_look()


func _apply_look() -> void:
	if character != null and not giver_look.is_empty():
		character.set_look(CharacterLook.from_json(giver_look))


## The spawn payload's `client` carries the giver's name.
func set_client(id: StringName) -> void:
	giver_name = String(id)
	if is_inside_tree():
		_apply_name()


func _apply_name() -> void:
	if giver_name.is_empty():
		return
	display_name = giver_name
	storage_label = "%s's pockets" % giver_name
	if name_tag != null:
		name_tag.text = giver_name
	if interactable != null:
		interactable.display_name = giver_name
		interactable.refresh_visuals()
	_refresh_living_interactable()


func _apply_archetype() -> void:
	super._apply_archetype()
	_apply_look()
	_apply_name()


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
	if serves != &"":
		_open_fixed(player)
		return
	var owner := String(get_meta(&"job_key", ""))
	if not owner.is_empty() and Jobs != null and owner != Jobs.job_key_for(player):
		_present_to(player.peer_id, "Not you, I'm waiting on somebody.", [{"id": &"leave", "label": "Leave"}])
		return
	var line := Jobs.giver_line(player) if Jobs != null else ""
	if line.is_empty() or _leaving:
		_present_to(player.peer_id, "Job's handed out. Get moving.", [{"id": &"leave", "label": "Leave"}])
		return
	_present_to(player.peer_id, line, _take_options(player))


## Placed giver: the brief for a player on this giver's job, else a brush-off.
func _open_fixed(player: Player) -> void:
	var line := Jobs.giver_line(player) if Jobs != null else ""
	var job: Dictionary = Jobs.job_for(player) if Jobs != null else {}
	if not line.is_empty() and StringName(String(job.get("template", ""))) == serves:
		_present_to(player.peer_id, line, _take_options(player))
		return
	var idle := Jobs.fixed_idle_line(serves, player) if Jobs != null else ""
	_present_to(player.peer_id, idle, [{"id": &"leave", "label": "Leave"}])


## "Got it" on a brief, "Take the money" when the worker is back for the pay.
func _take_options(player: Player) -> Array:
	var paying := Jobs != null and Jobs.is_payday(player)
	return [
		{"id": OPT_TAKE, "label": Jobs.PAYDAY_OPTION if paying else "Got it", "mark": true},
		{"id": &"leave", "label": "Not yet"},
	]


func _handle_option(option_id: StringName, peer: int) -> void:
	if option_id != OPT_TAKE:
		super._handle_option(option_id, peer)
		return
	if not NetUtil.is_server(self):
		return
	var player := NetUtil.player_for_peer(peer)
	if player == null:
		return
	var owner_key := String(get_meta(&"job_key", ""))
	var mine := (owner_key.is_empty() or owner_key == Jobs.job_key_for(player)) and (serves == &""
		or StringName(String(Jobs.job_for(player).get("template", ""))) == serves)
	var paying := Jobs.is_payday(player)
	if mine and Jobs.server_talked(player):
		# "Got it" is a one-shot: the reply list drops it, only Leave stays.
		if not _leaving:
			_present_to(peer, "Pleasure doing business. Now get lost." if paying else _after_take_line(player),
				[{"id": &"leave", "label": "Leave"}])
		return
	# A second click on a stale list (a double click over the wire): show where
	# things stand. Nothing is handed over twice, server_talked only acts on
	# a job's talk step.
	if not _leaving and _talking_to == peer:
		_open_dialogue(player)


## What the giver says once the brief is taken: a placed broker points at
## the next step (Lenny: the counter), a spawned giver just waves them off.
func _after_take_line(player: Player) -> String:
	if serves != &"" and Jobs != null:
		return "Go on then. %s" % Jobs.fixed_idle_line(serves, player)
	return "Go on then."


func _can_spot_guns() -> bool:
	return false
