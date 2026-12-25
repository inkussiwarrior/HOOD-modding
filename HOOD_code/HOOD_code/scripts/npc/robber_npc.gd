class_name RobberNpc
extends HostileNpc

## The street stick-up ([WorldEventCatalog] `robber`, started by [WorldEvents]).
## A masked gunman spawns out of the victim's view, runs in with his pistol
## out, stops a few metres off and sticks them up: the victim's view turns
## onto him ([ViewFocus], local) and the host opens the talk on their screen
## only. Everyone else just sees a masked guy holding someone up.
##
## The talk (server-side, [method _handle_option]):
##   Refuse -> "You sure?" -> Yes: one shot (the normal hit path), he runs;
##     No: back to the options.
##   Give -> the victim picks up to `give_max` stacks ([GiveItemsWindow]); he
##     pockets them and either takes it or calls it light and asks again.
##   "I got nothing" -> he walks off, or calls bullshit (that reply is gone).
##   Walking off on him (Esc, past the talk leash) counts as "yes, I'm sure".
## Any hit from anyone turns him into a normal [HostileNpc] gunfight with
## whoever shot (the talk ends); when that is over he runs. Killed, he is a
## searchable body: his own pockets plus whatever he took. Running off, he
## despawns once nobody is close or can see him.

const SCENE := "res://scenes/npc/robber_npc.tscn"
const ARCHETYPE := &"robber"
## Room in his pockets for his own loot plus a few rounds of hand-overs.
const ROBBER_SLOTS := 12
const RUN_SPEED := 4.8
## Flight: a spot this far from the victim, again further when reached.
const FLEE_DISTANCE := 45.0
## Despawns once every player is past [constant GONE_RANGE] and none can see
## him, or past [constant GONE_FAR] whatever they see.
const GONE_RANGE := 18.0
const GONE_FAR := 45.0
## Gone whatever happens after this long running.
const FLEE_SECONDS := 40.0
## A finished talk (paid, walked off) closes itself after this.
const DONE_CLOSE_SECONDS := 2.6
## The bubble line, then the shot.
const SHOT_DELAY := 0.45
const SIGHT_MASK := 1 | 16 | 128

enum Phase { NONE, APPROACH, TURN, TALK, SHOOT, FLEE }
enum Talk { MAIN, SURE, GIVING, DONE }

## The catalog row's `robber` tuning (+ `forced` for the F3 trigger).
var tuning: Dictionary = {}
var victim_peer := 0
var phase: int = Phase.NONE
var talk: int = Talk.MAIN
## Last talk branch resolved (tests): &"sure", &"back", &"short", &"paid",
## &"left", &"called_bs", &"shot", &"aborted".
var outcome: StringName = &""
## What the victim handed over, in order: {id, count}.
var taken: Array[Dictionary] = []
## Tests: the next rolls come from here (0..1) before randf().
var forced_rolls: Array[float] = []

var _phase_left := 0.0
var _shorts := 0
var _no_lies := false
var _flee_to := Vector3.INF
var _flee_time := 0.0
var _gone_check := 0.0
var _close_left := -1.0
var _event_live := false


## [WorldEvents] hook: spawn the robber at [param at] facing [param player]
## and send him in. Host only; null when the spawner is full.
static func start_event(row: Dictionary, player: Player, at: Vector3) -> Node:
	var spec: Dictionary = (row.get("robber", {}) as Dictionary).duplicate()
	spec["forced"] = bool(row.get("forced", false))
	var to_player := player.global_position - at
	var node := WorldRuntime.spawn_npc(StringName(spec.get("archetype", ARCHETYPE)), at, 0.0,
		String(spec.get("scene", SCENE)), "", NodePath(), 0.0,
		{"yaw": atan2(-to_player.x, -to_player.z), "victim": player.peer_id}) as RobberNpc
	if node == null:
		return null
	node.begin(player, spec)
	return node


## Every peer, before the body enters the tree (spawn payload).
func apply_spawn_extra(data: Dictionary) -> void:
	victim_peer = int(data.get("victim", 0))
	# Every peer holds him: a bystander anywhere near should see the hold-up.
	set_meta(&"net_public", true)
	set_meta(&"quest_no_save", true)


func _ready() -> void:
	super._ready()
	if inventory != null:
		inventory.slot_count = ROBBER_SLOTS
		inventory._ensure_size(ROBBER_SLOTS)
	leash_range = 0.0
	lose_sight_seconds = 10.0
	if NetUtil.is_server(self):
		net_melee = false


## Host: off he goes after [param player].
func begin(player: Player, spec: Dictionary) -> void:
	tuning = spec
	victim_peer = player.peer_id
	_event_live = true
	net_melee = false
	_ensure_pockets()
	_set_phase(Phase.APPROACH, float(tuning.get("approach_seconds", 30.0)))
	say_line(DialogueBank.random_line(ARCHETYPE, "call_out"))


func _set_phase(next: int, seconds: float = 0.0) -> void:
	phase = next
	_phase_left = seconds
	_hold_full()
	_push_net_alert()


func can_talk() -> bool:
	return false


func is_busy() -> bool:
	return super.is_busy() or phase != Phase.NONE


func _needs_full_tick() -> bool:
	return super._needs_full_tick() or phase != Phase.NONE


func _physics_process(delta: float) -> void:
	if NetUtil.is_server(self) and phase != Phase.NONE and health > 0.0:
		_lod = 0
		_hold_full()
		if sync != null:
			sync.replication_interval = LOD_INTERVAL[0]
	super._physics_process(delta)


func _update_lod() -> void:
	if phase != Phase.NONE:
		_lod = 0
		return
	super._update_lod()


## His own pockets: street cash, rounds, sometimes the gun. What he takes
## goes in on top (filled at the start, so a death never wipes it).
func _fill_pockets() -> void:
	if not NetUtil.is_server(self) or inventory == null:
		return
	inventory.clear()
	if ItemDB.has_item(GameState.CASH_ID):
		inventory.add(GameState.CASH_ID, randi_range(15, 70))
	if ItemDB.has_item(&"pistol_ammo"):
		inventory.add(&"pistol_ammo", randi_range(3, 9))
	if ItemDB.has_item(&"pistol") and randf() < 0.35:
		inventory.add(&"pistol", 1)
	if ItemDB.has_item(&"robber_mask") and randf() < 0.3:
		inventory.add(&"robber_mask", 1)
	if ItemDB.has_item(&"pack_of_cigarettes") and randf() < 0.3:
		inventory.add(&"pack_of_cigarettes", 1)
	storage_label = "%s's pockets" % display_name


# --------------------------------------------------------------------------
# Server simulation
# --------------------------------------------------------------------------

func _simulate(delta: float) -> void:
	if _aggro or _returning or phase == Phase.NONE:
		super._simulate(delta)
		return
	_phase_left -= delta
	if not is_on_floor():
		velocity.y -= _gravity * delta
	else:
		velocity.y = 0.0
	match phase:
		Phase.APPROACH:
			_simulate_approach(delta)
		Phase.FLEE:
			_simulate_flee(delta)
		_:
			_simulate_hold(delta)
	nav.move(delta)
	net_position = global_position
	net_yaw = world_yaw()
	net_state = _state


func victim() -> Player:
	var p := NetUtil.player_for_peer(victim_peer)
	return p if p != null and is_instance_valid(p) else null


func _simulate_approach(delta: float) -> void:
	var v := victim()
	if v == null or v.is_dead() or v.is_in_vehicle() or v.is_sitting() or _phase_left <= 0.0 \
			or (not bool(tuning.get("forced", false)) and _victim_off_street(v)):
		outcome = &"aborted"
		_start_flee()
		return
	var dist := _horizontal_distance(v.global_position)
	if dist <= float(tuning.get("stop_range", 3.0)) and _has_los(v):
		_start_stickup(v)
		return
	ped_chase_toward(v.global_position, delta, RUN_SPEED)
	if _state == 1:
		_state = STATE_CHASE


## The victim went somewhere it would not start (indoors, a heist began...).
func _victim_off_street(v: Player) -> bool:
	if Heists != null and not Heists.is_idle():
		return true
	return WorldEvents.place_blocker(v.global_position) != ""


func _start_stickup(v: Player) -> void:
	velocity.x = 0.0
	velocity.z = 0.0
	_state = 2
	_talking_to = v.peer_id
	_face_point(v.global_position, 1.0)
	talk = Talk.MAIN
	_set_phase(Phase.TURN, float(tuning.get("turn_seconds", 1.15)))
	_focus_victim()


## Facing the victim, gun up: the turn, the talk, the beat before the shot.
func _simulate_hold(delta: float) -> void:
	var v := victim()
	if v == null or v.is_dead():
		_close_talk()
		_start_flee()
		return
	_face_point(v.global_position, delta)
	nav.brake(delta, 14.0)
	_state = 2
	match phase:
		Phase.TURN:
			if _talking_to == 0:
				_shoot_and_run()
			elif _phase_left <= 0.0:
				phase = Phase.TALK
				_present_main(_line("stickup"))
		Phase.TALK:
			if talk == Talk.DONE:
				_close_left -= delta
				if _close_left <= 0.0 or _talking_to == 0:
					_close_talk()
					_start_flee()
			elif _talking_to == 0:
				# Walked off (talk leash) or the sheet went away: same as a no.
				_shoot_and_run()
		Phase.SHOOT:
			if _phase_left <= 0.0:
				_fire_at_victim()
				_start_flee()


func _start_flee() -> void:
	if _talking_to != 0:
		_close_talk()
	_flee_time = 0.0
	_gone_check = 0.0
	_flee_to = _flee_point()
	_set_phase(Phase.FLEE)


func _flee_point() -> Vector3:
	var v := victim()
	var away := global_position - (v.global_position if v != null else global_position + global_basis.z)
	away.y = 0.0
	away = away.normalized() if away.length_squared() > 0.0001 else -global_basis.z
	var spot := global_position + away * FLEE_DISTANCE
	if NpcNav.is_ready():
		spot = NpcNav.closest_point(spot)
	return spot


func _simulate_flee(delta: float) -> void:
	_flee_time += delta
	_gone_check -= delta
	if _gone_check <= 0.0:
		_gone_check = 0.5
		if _flee_time >= FLEE_SECONDS or _out_of_sight():
			_despawn()
			return
	if _horizontal_distance(_flee_to) < 1.5:
		_flee_to = _flee_point()
	ped_chase_toward(_flee_to, delta, RUN_SPEED)
	if _state == 1:
		_state = STATE_CHASE


## Nobody close, and nobody near enough to matter can see him.
func _out_of_sight() -> bool:
	var space := get_world_3d().direct_space_state
	var chest := global_position + Vector3.UP * 1.3
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var p := node as Player
		if p == null or not is_instance_valid(p):
			continue
		var dist := global_position.distance_to(p.global_position)
		if dist < GONE_RANGE:
			return false
		if dist < GONE_FAR and not p.is_dead() and space != null:
			var eye := p.global_position + Vector3.UP * 1.6
			if NpcCombat.segment_clear(space, eye, chest, [get_rid(), p.get_rid()], SIGHT_MASK):
				return false
	return true


func _despawn() -> void:
	phase = Phase.NONE
	_event_live = false
	queue_free()


# --------------------------------------------------------------------------
# The talk
# --------------------------------------------------------------------------

func _line(key: String) -> String:
	return DialogueBank.random_line(ARCHETYPE, key)


func _reply(key: String) -> String:
	var replies: Dictionary = DialogueBank.archetype(ARCHETYPE).get("replies", {})
	return String(replies.get(key, key))


func main_options() -> Array:
	var out: Array = [
		{"id": &"rob_refuse", "label": _reply("refuse")},
		{"id": &"rob_give", "label": _reply("give")},
	]
	if not _no_lies:
		out.append({"id": &"rob_nothing", "label": _reply("nothing")})
	return out


func _present_main(text: String) -> void:
	talk = Talk.MAIN
	_present_to(victim_peer, text, main_options())


func _present_done(text: String) -> void:
	talk = Talk.DONE
	_close_left = DONE_CLOSE_SECONDS
	_present_to(victim_peer, text, [{"id": &"leave", "label": _reply("done")}])


func _handle_option(option_id: StringName, peer: int) -> void:
	if peer != victim_peer or phase != Phase.TALK:
		return
	match option_id:
		&"leave":
			if talk == Talk.DONE:
				_talking_to = 0
				_start_flee()
			elif talk != Talk.GIVING:
				_shoot_and_run()
		&"rob_refuse":
			if talk == Talk.MAIN:
				talk = Talk.SURE
				outcome = &"sure"
				_present_to(victim_peer, _line("sure"), [
					{"id": &"rob_sure_yes", "label": _reply("sure_yes")},
					{"id": &"rob_sure_no", "label": _reply("sure_no")},
				])
		&"rob_sure_yes":
			if talk == Talk.SURE:
				_shoot_and_run()
		&"rob_sure_no":
			if talk == Talk.SURE:
				outcome = &"back"
				_present_main(_line("back_down"))
		&"rob_give":
			if talk == Talk.MAIN:
				talk = Talk.GIVING
				_open_give_for(victim())
		&"rob_nothing":
			if talk == Talk.MAIN and not _no_lies:
				_resolve_nothing()


func _resolve_nothing() -> void:
	var v := victim()
	var broke := v == null or pocket_value(v.inventory) < int(tuning.get("broke_value", 25))
	var chance := float(tuning.get("nothing_leave_chance_broke" if broke else "nothing_leave_chance", 0.5))
	if roll() < chance:
		outcome = &"left"
		_present_done(_line("broke_leave"))
		return
	outcome = &"called_bs"
	_no_lies = true
	_present_main(_line("call_bs"))


func _shoot_and_run() -> void:
	outcome = &"shot"
	talk = Talk.DONE
	if _talking_to != 0:
		_close_talk()
	say_line(_line("shoot"))
	_set_phase(Phase.SHOOT, SHOT_DELAY)


## One round into the victim's chest through the normal hit path (armour,
## blood, hit react, death if they were already low).
func _fire_at_victim() -> void:
	var v := victim()
	if v == null or v.is_dead():
		return
	var muzzle := global_position + Vector3.UP * NpcCombat.STAND_MUZZLE - global_basis.z * 0.62
	var dir := v.los_position() - muzzle
	dir = dir.normalized() if dir.length_squared() > 0.0001 else -global_basis.z
	v.apply_hit(float(tuning.get("shot_damage", 34.0)), muzzle, shot_knockback, dir, _combat_source())
	WorldRuntime.report_combat(global_position, &"gun")
	_rpc_fire.rpc()


## Server, for this robber's victim: what one hand-over is worth ($ cash,
## goods at their `sell_value`).
static func stack_value(id: StringName, count: int) -> int:
	if GameState.is_cash(id):
		return count
	var item := ItemDB.get_item(id)
	return maxi(0, item.sell_value) * count if item != null else 0


static func pocket_value(inv: Inventory) -> int:
	if inv == null:
		return 0
	var total := 0
	for i in inv.slots.size():
		var id := inv.slot_id(i)
		if id != &"":
			total += stack_value(id, inv.slot_count_at(i))
	return total


func roll() -> float:
	if not forced_rolls.is_empty():
		return forced_rolls.pop_front()
	return randf()


## Most stacks one hand-over takes (the tuning lives on the host only, so
## clients read the catalog row).
func give_limit() -> int:
	var spec: Dictionary = tuning
	if spec.is_empty():
		spec = WorldEventCatalog.row(WorldEventCatalog.ROBBER).get("robber", {})
	return maxi(1, int(spec.get("give_max", 2)))


# --------------------------------------------------------------------------
# Hand-over (GiveItemsWindow)
# --------------------------------------------------------------------------

func _open_give_for(player: Player) -> void:
	if player == null:
		return
	if player.is_local:
		GiveItemsWindow.open_for(self)
	else:
		_rpc_open_give.rpc_id(player.peer_id)


@rpc("authority", "call_remote", "reliable")
func _rpc_open_give() -> void:
	GiveItemsWindow.open_for(self)


## Client: hand these bag slots over (empty = backed out of the picker).
func request_give(slots: Array) -> void:
	if NetUtil.is_server(self):
		_server_give(_local_peer(), slots)
	else:
		_rpc_give.rpc_id(1, slots)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_give(slots: Array) -> void:
	if NetUtil.is_server(self):
		_server_give(multiplayer.get_remote_sender_id(), slots)


func _server_give(peer: int, slots: Array) -> void:
	if peer != victim_peer or phase != Phase.TALK or talk != Talk.GIVING:
		return
	var v := victim()
	if v == null:
		return
	var picked: Array[int] = []
	for raw: Variant in slots:
		var i := int(raw)
		if i < 0 or i >= v.inventory.slots.size() or picked.has(i) or v.inventory.is_slot_empty(i):
			continue
		picked.append(i)
		if picked.size() >= give_limit():
			break
	if picked.is_empty():
		_present_main(_line("cancel_give"))
		return
	var value := 0
	for i: int in picked:
		var dest := inventory.first_empty_slot()
		if dest < 0:
			break
		var id := v.inventory.slot_id(i)
		var count := v.inventory.slot_count_at(i)
		Inventory.exchange_slots(v.inventory, i, inventory, dest)
		# Every peer sees it leave the victim's chest for his ([ItemFly]).
		_rpc_hand_over.rpc(id, v.global_position + Vector3.UP * ItemFly.CHEST, 0.12 * taken.size())
		taken.append({"id": id, "count": count})
		value += stack_value(id, count)
	_pockets_stashed = true
	var light := value < int(tuning.get("enough_value", 60))
	var chance := float(tuning.get("short_chance_light" if light else "short_chance", 0.2))
	if _shorts < int(tuning.get("short_max", 2)) and roll() < chance:
		_shorts += 1
		outcome = &"short"
		_present_main(_line("short"))
		return
	outcome = &"paid"
	_present_done(_line("paid"))


@rpc("authority", "call_local", "reliable")
func _rpc_hand_over(item_id: StringName, from: Vector3, delay: float) -> void:
	if is_inside_tree():
		ItemFly.item_into_player(item_id, from, self, delay)


## The victim's talk sheet and picker both go (a hit, a fight, the end).
func _close_talk() -> void:
	var peer := _talking_to
	super._close_talk()
	if peer == 0:
		return
	if peer == multiplayer.get_unique_id():
		_rpc_end_view()
	elif NetUtil.can_see(self, peer):
		_rpc_end_view.rpc_id(peer)


## Victim's machine: the picker shuts and the view lets go of him.
@rpc("authority", "call_remote", "reliable")
func _rpc_end_view() -> void:
	GiveItemsWindow.close_for(self)
	ViewFocus.release(self)


# --------------------------------------------------------------------------
# The victim's view
# --------------------------------------------------------------------------

func _focus_victim() -> void:
	if victim_peer == multiplayer.get_unique_id():
		_rpc_focus_view()
	elif NetUtil.can_see(self, victim_peer):
		_rpc_focus_view.rpc_id(victim_peer)


## Victim's machine: the view turns onto him (smooth, [ViewFocus]); the talk
## sheet follows a beat later.
@rpc("authority", "call_remote", "reliable")
func _rpc_focus_view() -> void:
	ViewFocus.focus(self)


# --------------------------------------------------------------------------
# Fights and death
# --------------------------------------------------------------------------

## Shot by anyone: fight whoever did it (the talk ends).
func _on_damaged(amount: float) -> void:
	if not NetUtil.is_server(self) or health <= 0.0:
		return
	var shooter := NetUtil.player_for_peer(last_hit_peer) if last_hit_peer != 0 else null
	if shooter != null and not shooter.is_dead():
		_start_aggro(shooter)
		if combat != null:
			combat.notice_hurt()
		return
	super._on_damaged(amount)


func _start_aggro(player: Player) -> void:
	if player == null or player.is_dead() or _aggro:
		return
	if phase != Phase.NONE:
		if _talking_to != 0:
			_close_talk()
		phase = Phase.NONE
		say_line(_line("fight"))
	super._start_aggro(player)


## The fight is over (lost them, they died): he runs.
func _reset_hunt() -> void:
	super._reset_hunt()
	if NetUtil.is_server(self) and _event_live and health > 0.0 and phase == Phase.NONE:
		_start_flee()


func _on_died() -> void:
	_event_live = false
	phase = Phase.NONE
	super._on_died()


func _push_net_alert() -> void:
	var armed := _aggro or phase == Phase.APPROACH or phase == Phase.TURN \
		or phase == Phase.TALK or phase == Phase.SHOOT
	net_alert = 2 if armed else 0
	if _suspect != null and is_instance_valid(_suspect):
		net_target_peer = _suspect.peer_id
	else:
		net_target_peer = victim_peer if phase != Phase.NONE else 0
	if armed:
		_draw()
	else:
		_holster()
