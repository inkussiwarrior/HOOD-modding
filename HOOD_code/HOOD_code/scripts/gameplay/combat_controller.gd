class_name CombatController
extends Node

## Melee swings and gunshots. Guns spawn visible projectiles; the server
## spends ammo and the projectiles do the traces.

const HIT_MASK := 1 | 2 | 4 | 16 | 64
const MELEE_RADIUS := 0.5

const FIST_DAMAGE := 8.0
const FIST_RANGE := 1.55
const FIST_COOLDOWN := 0.5
const FIST_KNOCKBACK := 3.2
## A client's muzzle point is used for its shot when it lies this close to the
## server copy's eye (the first-person muzzle is under a metre out).
const MUZZLE_HINT_RANGE := 1.5
## Reload clip level and reach ([member ItemData.reload_sound]).
const RELOAD_SOUND_DB := -4.0
const RELOAD_SOUND_RANGE := 30.0
## Rifle-class shot (M4_Fire, [method _fx] on every peer): level and the random
## pitch range each round gets, so a burst never repeats one sample. Level
## and cap are both 9.5 dB (x3) over the first pass (-2 / 3): the clip was
## too quiet next to the pistol.
const RIFLE_DB := 7.5
const RIFLE_MAX_DB := 12.5
const RIFLE_PITCH := Vector2(0.9, 1.1)
## Drop (m/s^2) of a bullet and of a shotgun pellet. Pellets fly at the
## shotgun's [member ItemData.projectile_speed] (70) and drop about 0.1 m by
## 30 yd, so the 40 in pattern stays round the crosshair.
const BULLET_GRAVITY := 2.2
const PELLET_GRAVITY := 1.5
## Rounds leave the muzzle toward the first thing on the crosshair
## ([method _shot_axis]) when it lies at least this far ahead of the muzzle;
## nearer (a wall between the eye and the gun), straight along the aim.
const AIM_MIN_AHEAD := 0.25
## A shot that went out on the first tick (or frame, up to this long) it
## could keeps the rest of that wait toward the next ([method _next_ready]):
## held fire averages [member ItemData.attack_cooldown] on 60 Hz ticks and
## at 20-60 fps (0.09 s = 666 rpm, not the 6-tick 600). A longer hitch
## starts the clock again rather than firing a catch-up burst.
const TICK_CARRY_MAX := 0.05
## Host, a client's shots: one may arrive this much before its cooldown ends
## (network jitter bunches held fire), like a rate limiter's burst; the rate
## over time stays [member ItemData.attack_cooldown]. The host's own shots
## get 0.02.
const REMOTE_SLACK := 0.06
## A client's report of its round on a dead body ([method _rpc_corpse_hit]):
## how far from the body as it lies on the server the point may be (the
## ragdoll fell differently on each peer), and how long after the rounds'
## flight a report still counts (latency).
const CORPSE_REPORT_REACH := 4.0
const CORPSE_REPORT_SLACK := 0.4
## A client's melee blow on a dead body ([method _predict_melee_corpse]):
## how long after the click (past the knife's strike frame) its report counts.
const CORPSE_MELEE_SLACK := 1.0
## ...and how far past the weapon's reach from the eye its point may be (m).
const CORPSE_MELEE_REACH := 1.0

var _player: Player
var _ready_at := 0.0
## Server, a remote owner's gun: the weapon it last fired, how many reports
## of rounds on dead bodies it may still send ([method _rpc_corpse_hit]) and
## until when (the rounds' flight).
var _corpse_item: ItemData
var _corpse_reports := 0
var _corpse_until := 0.0
var _muzzle: OmniLight3D
var _fists: ItemData
## Server, during one swing: it struck a person (an NPC, or a player with
## friendly fire on), not only air, a wall or a crate.
var _struck_person := false
## Server, while a melee swing resolves: the end of its reach (INF otherwise),
## for the contact point of its blood ([method Damage.melee_contact]).
var _swing_to := Vector3.INF


func _ready() -> void:
	_player = get_parent() as Player


## Local LMB. True when the selected item is a weapon (click is consumed),
## or when empty hands throw a punch.
func handle_use() -> bool:
	if _player == null or not _player.is_local:
		return false
	if not UIManager.gameplay_has_focus():
		return false
	var item := _player.inventory.selected_item()
	if _player.is_weapon_holstered():
		item = null
	var fists := item == null
	if fists:
		if not _can_unarmed():
			return false
		item = _fist_item()
	elif not item.is_weapon():
		return false
	var now := _now()
	if now < _ready_at:
		return true
	if not fists and item.is_gun() and _player.is_reloading():
		return true
	if not fists and item.is_gun() and _gun_view_drawing():
		return true
	if not fists and item.is_gun() and not _has_shot_ammo(item):
		_deny_empty(item)
		_ready_at = now + 0.18
		return true
	if fists:
		if _player.arms_view != null:
			_player.arms_view.play_punch()
		if _player.head != null:
			_player.head.add_attack_kick(false)
		_play_body_swing(item.id)
	elif item.is_gun():
		if item.uses_magazine() and not NetUtil.is_server(self) and not _player.dev_unlimited_ammo:
			var need := maxi(1, item.ammo_per_shot)
			_player.set_magazine_rounds(item.id, _player.magazine_rounds(item.id) - need)
		_player.hand.play_recoil()
		if _player.head != null:
			_player.head.add_attack_kick(true, item.pellet_count > 1)
	else:
		_player.hand.play_use()
		if _player.head != null:
			_player.head.add_attack_kick(false)
		_play_body_swing(item.id)
	if NetUtil.is_server(self):
		_server_attack()
	else:
		_ready_at = _next_ready(now, item.attack_cooldown)
		var muzzle := Vector3.INF
		if not fists and item.is_gun():
			muzzle = _muzzle_point(_player.aim_direction())
			_predict_gun(item, muzzle)
		_rpc_attack.rpc_id(1, muzzle)
		if not item.is_gun():
			_predict_melee_corpse(item)
	return true


## [param muzzle]: where the shooter's own first-person muzzle was (hip or
## aimed), so everyone sees the shot leave the gun; INF for melee.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_attack(muzzle: Vector3 = Vector3.INF) -> void:
	if not NetUtil.is_server(self) or _player == null:
		return
	if multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	if not _remote_can_act():
		return
	_server_attack(muzzle)


## Server: the states the owner's own input refuses ([method Player._request_use])
## hold for its RPCs too, so shots still in flight when it dies, goes down or
## is thrown do not leave the body (and a changed client cannot fire from a seat).
func _remote_can_act() -> bool:
	return not (_player.is_dead() or _player.is_downed() or _player.is_ragdolling()
			or _player.is_in_vehicle() or _player.is_sitting())


## [param muzzle]: a client's muzzle point ([method _rpc_attack]); the host's
## own shots read its viewmodel.
func _server_attack(muzzle: Vector3 = Vector3.INF) -> void:
	if _player == null or _player.inventory == null:
		return
	var item := _player.inventory.selected_item()
	if _player.is_weapon_holstered():
		item = null
	if item == null:
		if _player.carry != null and _player.carry.is_carrying():
			return
		item = _fist_item()
	elif not item.is_weapon():
		return
	var now := _now()
	if now < _ready_at - (0.02 if _player.is_local else REMOTE_SLACK):
		return
	_ready_at = _next_ready(now, item.attack_cooldown)
	if not item.is_gun() and _melee_client_reports():
		# The swinger reports its blow on a dead body itself ([method _predict_melee_corpse]).
		_corpse_item = item
		_corpse_reports = mini(_corpse_reports + 1, 2)
		_corpse_until = now + ArmsViewmodel.strike_seconds(item.id) + CORPSE_MELEE_SLACK

	if item.is_gun():
		_server_gun(item, muzzle)
	elif ArmsViewmodel.strike_seconds(item.id) > 0.0:
		_server_melee_late(item, ArmsViewmodel.strike_seconds(item.id))
	else:
		_server_melee(item)


## A knife: everyone sees the swing now, the blade lands
## [param delay] later, on the first-person swing's strike frame
## ([method ArmsViewmodel.strike_seconds]). Nothing lands when the swinger
## can no longer act or put the blade away meanwhile.
func _server_melee_late(item: ItemData, delay: float) -> void:
	_fx.rpc(&"melee_swing", false, String(item.id))
	get_tree().create_timer(delay, true, true).timeout.connect(func() -> void:
		if not is_instance_valid(_player) or not _player.is_inside_tree() or _player.inventory == null:
			return
		if not _remote_can_act() or _player.is_weapon_holstered() \
				or _player.inventory.selected_item() != item:
			return
		_server_melee(item, true))


func _can_unarmed() -> bool:
	if _player == null:
		return false
	if _player.carry != null and (_player.carry.is_carrying() or _player.carry.would_grab()):
		return false
	if _player.builder != null and _player.builder.is_previewing():
		return false
	if _player.arms_view != null and not _player.arms_view.can_punch() \
			and not (_third_person_fists() and _player.arms_view.fists_ready()):
		return false
	return true


## Third person with empty hands and no phone up: the first-person arms are
## hidden, but the body throws the punch ([method _play_body_swing]).
func _third_person_fists() -> bool:
	return _player.is_third_person() and (_player.phone == null or not _player.phone.is_raised())


## The swinger's own body plays the third-person swing at the click
## ([method CharacterVisual.play_melee_attack]); every other peer plays it on
## the server's word ([method _fx]).
func _play_body_swing(item_id: StringName) -> void:
	if _player.character != null:
		_player.character.play_melee_attack(item_id)


func _fist_item() -> ItemData:
	if _fists != null:
		return _fists
	_fists = ItemData.new()
	_fists.id = &"fists"
	_fists.display_name = "Fists"
	_fists.weapon_kind = ItemData.WeaponKind.MELEE
	_fists.damage = FIST_DAMAGE
	_fists.attack_range = FIST_RANGE
	_fists.attack_cooldown = FIST_COOLDOWN
	_fists.knockback = FIST_KNOCKBACK
	return _fists


func handle_reload() -> bool:
	if _player == null or not _player.is_local:
		return false
	if not UIManager.gameplay_has_focus():
		return false
	if _player.builder != null and _player.builder.is_previewing():
		return false
	var item := _player.drawn_weapon()
	if item == null or not item.uses_magazine():
		return false
	if _player.is_reloading():
		return false
	if _gun_view_drawing():
		return false
	if not _can_reload(item):
		_deny_reload(item)
		return false
	if NetUtil.is_server(self):
		if not _apply_reload(item):
			_deny_reload(item)
			return false
	else:
		_predict_reload(item)
		_rpc_reload.rpc_id(1)
	_play_reload(item)
	return true


@rpc("any_peer", "call_remote", "reliable")
func _rpc_reload() -> void:
	if not NetUtil.is_server(self) or _player == null:
		return
	if multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	if _player.is_dead() or _player.is_downed():
		return
	var item := _player.drawn_weapon()
	if item == null or not item.uses_magazine():
		return
	if _apply_reload(item):
		_play_reload_sound(item)
		_relay_reload_sound(item, _player.peer_id)
	_player.sync_magazine(item.id)


## [param swung]: the swing already played on every peer
## ([method _server_melee_late]); only the thud of a landed blow follows.
func _server_melee(item: ItemData, swung := false) -> void:
	var origin := _player.aim_origin()
	var forward := _player.aim_direction()
	var reach := maxf(0.6, item.attack_range)
	var hit := _trace(origin, origin + forward * reach)
	var landed := false
	_struck_person = false
	_swing_to = origin + forward * reach
	if not hit.is_empty():
		landed = _apply_hit(hit, item, origin, 1.0)
	if not landed:
		landed = _melee_sphere(origin + forward * (reach * 0.72), item, origin)
	_swing_to = Vector3.INF
	# A swing at the air (or a wall, a crate) is no noise: nobody flees,
	# draws or calls it in. Only a blow that lands on someone is a fight the
	# street hears. Gunshots always report ([method _server_gun]).
	if _struck_person:
		WorldRuntime.report_combat(_player.global_position, &"melee")
	_struck_person = false
	if not swung:
		_fx.rpc(&"melee", landed, String(item.id))
	elif landed:
		_fx.rpc(&"melee_land", true, String(item.id))


## Server: this swinger is a client, so its blows on dead bodies are its own
## to report ([method _predict_melee_corpse]); ragdolls lie differently on
## every peer. The host's are traced here (as rounds, [method Projectile._client_reports]).
func _melee_client_reports() -> bool:
	return _player != null and _player.peer_id != NetUtil.SERVER_ID


## [param victim] is a dead body (a downed crewmate is not: it still takes
## friendly fire).
static func _is_body(victim: Node3D) -> bool:
	if victim is Player:
		return (victim as Player).is_dead() and not (victim as Player).is_downed()
	return victim != null and bool(victim.call(&"is_dead"))


## The swinging client, on its strike frame: the same reach as
## [method _server_melee] against the bodies on its own screen. A blow that
## meets a dead body sends where (the contact on its ragdoll,
## [method Damage.melee_contact]) to the server ([method _rpc_corpse_hit]);
## anything alive is the server's own trace.
func _predict_melee_corpse(item: ItemData) -> void:
	var delay := ArmsViewmodel.strike_seconds(item.id)
	if delay > 0.0:
		await get_tree().create_timer(delay, true, true).timeout
		if not is_instance_valid(_player) or not _player.is_inside_tree() or _player.inventory == null \
				or _player.inventory.selected_item() != item:
			return
	var origin := _player.aim_origin()
	var reach := maxf(0.6, item.attack_range)
	var to := origin + _player.aim_direction() * reach
	var hit := _trace(origin, to)
	var victim := Damage.victim_of(hit.get("collider")) if not hit.is_empty() else null
	if victim != null and not _is_body(victim):
		return
	var world := _player.get_world_3d()
	if victim == null and world != null:
		var sphere := SphereShape3D.new()
		sphere.radius = MELEE_RADIUS
		var params := PhysicsShapeQueryParameters3D.new()
		params.shape = sphere
		params.transform = Transform3D(Basis(), origin + _player.aim_direction() * (reach * 0.72))
		params.collision_mask = HIT_MASK
		params.exclude = [_player.get_rid()]
		for found: Dictionary in world.direct_space_state.intersect_shape(params, 8):
			var body := Damage.victim_of(found.get("collider"))
			if body != null and body != _player and _is_body(body):
				victim = body
				hit = found
				break
	if victim == null or victim == _player:
		return
	var contact := Damage.melee_contact(victim, origin, to)
	report_corpse_hit(victim, Dismember.bone_region(victim, hit.get("collider")), contact, contact - origin)


func _server_gun(item: ItemData, muzzle: Vector3 = Vector3.INF) -> void:
	if _player.is_reloading():
		return
	var need := maxi(1, item.ammo_per_shot)
	if not _player.dev_unlimited_ammo:
		if item.uses_magazine():
			if _player.magazine_rounds(item.id) < need:
				_fx.rpc(&"empty", false, String(item.id))
				return
			_player.set_magazine_rounds(item.id, _player.magazine_rounds(item.id) - need)
		elif item.ammo_item_id != &"":
			if not _player.inventory.remove(item.ammo_item_id, need):
				_fx.rpc(&"empty", false, String(item.id))
				return
	var forward := _player.aim_direction()
	var origin := _muzzle_point(forward)
	if muzzle.is_finite() and muzzle.distance_to(_player.aim_origin()) <= MUZZLE_HINT_RANGE:
		origin = muzzle
	var shotgun := item.pellet_count > 1
	var style := _shot_style(item, shotgun)
	for velocity: Vector3 in _round_velocities(item, origin, forward):
		WorldRuntime.spawn_projectile(
			origin, velocity, item.damage, item.knockback,
			_player.peer_id, round_gravity(item), round_life(item), style, &"player")
	WorldRuntime.report_combat(origin, &"shotgun" if shotgun else &"gun")
	_fx.rpc(style, true, String(item.id))
	if not _player.is_local:
		var rounds := maxi(1, item.pellet_count)
		_corpse_item = item
		_corpse_reports = mini(_corpse_reports + rounds, rounds * 3)
		_corpse_until = _now() + round_life(item) + CORPSE_REPORT_SLACK


## The firing client: its own round ([method Projectile._corpse_step]) hit
## [param victim], a dead body, on the limb [param region] (0 the trunk).
func report_corpse_hit(victim: Node3D, region: int, at: Vector3, shot_dir: Vector3) -> void:
	if _player == null or not _player.is_local or NetUtil.is_server(self) or victim == null \
			or not victim.is_inside_tree():
		return
	_rpc_corpse_hit.rpc_id(NetUtil.SERVER_ID, victim.get_path(), region, at, shot_dir)


## Client -> server: one of the sender's rounds (or a melee blow,
## [method _predict_melee_corpse]) reached a dead body on the sender's screen
## (ragdolls are not synced, the server cannot trace it).
## The server decides everything else: only while rounds it fired are in
## flight and no more reports than rounds ([member _corpse_reports]), a
## victim that is dead here too and lies within [constant CORPSE_REPORT_REACH]
## of the point, in the gun's range; then the usual rules
## ([method Npc.apply_corpse_hit]: blood, and the limb when the weapon severs).
@rpc("any_peer", "call_remote", "unreliable")
func _rpc_corpse_hit(victim_path: NodePath, region: int, at: Vector3, shot_dir: Vector3) -> void:
	if not NetUtil.is_server(self) or _player == null:
		return
	if multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	_server_corpse_report(get_node_or_null(victim_path), region, at, shot_dir)


func _server_corpse_report(victim: Node, region: int, at: Vector3, shot_dir: Vector3) -> void:
	if _corpse_reports <= 0 or _corpse_item == null or _now() > _corpse_until:
		return
	_corpse_reports -= 1
	if not (victim is Npc or victim is Player) or victim == _player:
		return
	if (region != 0 and not Dismember.BITS.has(region)) or not at.is_finite() or not shot_dir.is_finite() \
			or shot_dir.length_squared() < 0.0001:
		return
	var visual := victim.get(&"character") as CharacterVisual
	if visual == null:
		return
	var dist := _player.aim_origin().distance_to(at)
	# A blow reaches no further than the swing (and its sphere) from the eye.
	var slack := CORPSE_MELEE_REACH if _corpse_item.is_melee_weapon() else CORPSE_REPORT_REACH
	if dist > _corpse_item.attack_range + slack \
			or at.distance_to(visual.hips_world_position()) > CORPSE_REPORT_REACH:
		return
	# (The body checks that it is dead and down.)
	if _corpse_item.is_melee_weapon():
		# A blow: its point is the contact on the body the swinger sees.
		Damage.arm_melee(victim as Node3D, at, shot_dir)
	victim.call(&"apply_corpse_hit", region, at, shot_dir.normalized(), _corpse_item, dist, _corpse_item.damage)
	Damage.disarm_melee()


## Tracer look and the [method _fx] kind (which sound plays).
func _shot_style(item: ItemData, shotgun: bool) -> StringName:
	if shotgun:
		return &"shotgun"
	return &"rifle" if item.automatic else &"pistol"


## The firing client's own tracers: the same rounds as [method _server_gun]
## (axis, cone, speed, drop, life), drawn at once.
func _predict_gun(item: ItemData, origin: Vector3) -> void:
	var style := _shot_style(item, item.pellet_count > 1)
	for velocity: Vector3 in _round_velocities(item, origin, _player.aim_direction()):
		WorldRuntime.spawn_local_tracer(
			origin, velocity, round_gravity(item), round_life(item), style, _player.peer_id)


## Metres per second of [param item]'s rounds (its
## [member ItemData.projectile_speed], else 34 for pellets and 52 for bullets).
static func round_speed(item: ItemData) -> float:
	if item.projectile_speed > 1.0:
		return item.projectile_speed
	return 34.0 if item.pellet_count > 1 else 52.0


static func round_gravity(item: ItemData) -> float:
	return PELLET_GRAVITY if item.pellet_count > 1 else BULLET_GRAVITY


## Seconds a round flies: [member ItemData.attack_range] at [method round_speed].
static func round_life(item: ItemData) -> float:
	return clampf(item.attack_range / maxf(round_speed(item), 1.0), 0.35, 1.6)


## One velocity per round (a pellet each for a shotgun), from the muzzle
## [param origin] round [method _shot_axis] within the item's cone. Single
## bullets under 0.5 degrees fly dead on the axis.
func _round_velocities(item: ItemData, origin: Vector3, forward: Vector3) -> Array[Vector3]:
	var pellets := maxi(1, item.pellet_count)
	var speed := round_speed(item)
	var spread := item.spread_degrees if pellets > 1 or item.spread_degrees > 0.5 else 0.0
	var axis := _shot_axis(origin, forward, item.attack_range)
	var out: Array[Vector3] = []
	for i in pellets:
		out.append(spread_dir(axis, spread) * speed)
	return out


## Where a shot converges: the first body or surface on the camera's ray
## within [param reach] (past chain-link, like the rounds), else the ray's
## end.
func _aim_target(forward: Vector3, reach: float) -> Vector3:
	var eye := _player.aim_origin()
	var end := eye + forward * reach
	var world := _player.get_world_3d()
	if world == null:
		return end
	var params := PhysicsRayQueryParameters3D.create(eye, end)
	params.collision_mask = Projectile.HIT_MASK
	params.exclude = [_player.get_rid()]
	var hit := ShootThrough.ray(world.direct_space_state, params)
	return end if hit.is_empty() else hit["position"] as Vector3


## The shot's centre line from the muzzle [param origin]: toward the
## crosshair's [method _aim_target], so whatever sits on the crosshair is hit
## at any range though the gun hangs off the eye (rounds used to fly parallel
## to the aim from the muzzle and pass beside a close target); straight
## along [param forward] when that point is not
## [constant AIM_MIN_AHEAD] ahead of the muzzle.
func _shot_axis(origin: Vector3, forward: Vector3, reach: float) -> Vector3:
	var to := _aim_target(forward, reach) - origin
	if to.dot(forward) < AIM_MIN_AHEAD:
		return forward
	return to.normalized()


func _has_shot_ammo(item: ItemData) -> bool:
	if _player.dev_unlimited_ammo:
		return true
	var need := maxi(1, item.ammo_per_shot)
	if item.uses_magazine():
		return _player.magazine_rounds(item.id) >= need
	if item.ammo_item_id == &"":
		return true
	return _player.inventory.count_of(item.ammo_item_id) >= need


func _can_reload(item: ItemData) -> bool:
	if item == null or not item.uses_magazine():
		return false
	if _player.magazine_rounds(item.id) >= item.magazine_size:
		return false
	if item.ammo_item_id == &"":
		return false
	return _player.inventory.count_of(item.ammo_item_id) > 0


func _apply_reload(item: ItemData) -> bool:
	if not _can_reload(item):
		return false
	var space: int = item.magazine_size - _player.magazine_rounds(item.id)
	var take: int = mini(space, _player.inventory.count_of(item.ammo_item_id))
	if take < 1:
		return false
	if not _player.inventory.remove(item.ammo_item_id, take):
		return false
	_player.set_magazine_rounds(item.id, _player.magazine_rounds(item.id) + take)
	return true


## Client-only. Mag fill is predicted; reserve ammo is server-owned.
func _predict_reload(item: ItemData) -> void:
	if item == null or not item.uses_magazine():
		return
	var space: int = item.magazine_size - _player.magazine_rounds(item.id)
	var take: int = mini(space, _player.inventory.count_of(item.ammo_item_id))
	if take < 1:
		return
	_player.set_magazine_rounds(item.id, _player.magazine_rounds(item.id) + take)


func _gun_view(id: StringName) -> PistolViewmodel:
	if _player == null:
		return null
	for view: PistolViewmodel in _player._fp_guns():
		if view.handles(id):
			return view
	return null


func _gun_view_drawing() -> bool:
	if _player == null:
		return false
	for view: PistolViewmodel in _player._fp_guns():
		if view.is_drawing() or view.is_holstering():
			return true
	return false


func _play_reload(item: ItemData) -> void:
	var wait := 2.1
	var view := _gun_view(item.id)
	if view != null:
		wait = view.clip_length(&"reload")
		view.play_reload()
	_player.begin_reload(wait)
	_ready_at = _now() + wait
	# The gun's reload clip starts with the reload. A client hears its own at
	# once; the host relays it to everyone else when it accepts the reload
	# ([method _rpc_reload]).
	_play_reload_sound(item)
	if NetUtil.is_server(self):
		_relay_reload_sound(item, _player.peer_id)


func _play_reload_sound(item: ItemData) -> void:
	if item == null or item.reload_sound == &"" or _player == null:
		return
	Sfx.play_at(item.reload_sound, _player, RELOAD_SOUND_DB, randf_range(0.98, 1.03),
		RELOAD_SOUND_RANGE)


## Server: [param item]'s reload clip on every other peer's copy of this
## player (not [param skip_peer], who already played it).
func _relay_reload_sound(item: ItemData, skip_peer: int) -> void:
	if multiplayer.multiplayer_peer == null or item == null or item.reload_sound == &"":
		return
	for peer_id: int in multiplayer.get_peers():
		if peer_id == skip_peer:
			continue
		_rpc_reload_sound.rpc_id(peer_id, String(item.id))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_reload_sound(item_id: String) -> void:
	if not NetUtil.from_server(self):
		return
	_play_reload_sound(ItemDB.get_item(StringName(item_id)))


func _deny_empty(item: ItemData) -> void:
	_player.hand.play_deny()
	Sfx.play_ui(&"empty_click", -12.0)
	if item.uses_magazine() and item.ammo_item_id != &"" \
			and _player.inventory.count_of(item.ammo_item_id) > 0:
		UIManager.toast("Reload.", UIManager.ToastKind.WARN, 1.0)
	else:
		UIManager.toast("No ammo.", UIManager.ToastKind.WARN, 1.2)


func _deny_reload(item: ItemData) -> void:
	_player.hand.play_deny()
	if item != null and item.ammo_item_id != &"" \
			and _player.inventory.count_of(item.ammo_item_id) < 1:
		Sfx.play_ui(&"empty_click", -12.0)
		UIManager.toast("No ammo.", UIManager.ToastKind.WARN, 1.2)


func _muzzle_point(forward: Vector3) -> Vector3:
	if _player.hand != null and _player.hand.has_muzzle():
		return _player.hand.muzzle_point()
	if _player.camera == null:
		return _player.aim_origin() + forward * 0.4
	var cam: Camera3D = _player.camera
	return cam.global_position + forward * 0.42 + cam.global_basis.x * 0.14 + cam.global_basis.y * -0.08


func _melee_sphere(center: Vector3, item: ItemData, origin: Vector3) -> bool:
	var world := _player.get_world_3d()
	if world == null:
		return false
	var sphere := SphereShape3D.new()
	sphere.radius = MELEE_RADIUS
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = sphere
	params.transform = Transform3D(Basis(), center)
	params.collision_mask = HIT_MASK
	params.exclude = [_player.get_rid()]
	var hits := world.direct_space_state.intersect_shape(params, 8)
	var landed := false
	for hit: Dictionary in hits:
		if _apply_hit(hit, item, origin, 1.0):
			landed = true
	return landed


func _apply_hit(hit: Dictionary, item: ItemData, origin: Vector3, scale: float) -> bool:
	var victim := Damage.victim_of(hit.get("collider"))
	var point: Vector3 = hit.get("position", origin)
	var shot_dir := point - origin
	# A melee blow bleeds where it meets the body ([method Damage.arm_melee]).
	var melee := victim != null and _swing_to.is_finite()
	var contact := point
	if melee and not (_melee_client_reports() and _is_body(victim)):
		contact = Damage.melee_contact(victim, origin, _swing_to)
	if victim is Npc:
		# A blow on a protected body (contacts, a shop's employee) lands on
		# nothing: no fight for the street to hear.
		_struck_person = _struck_person or not (victim as Npc).is_protected_npc()
		if (victim as Npc).is_dead():
			# A client's blow on a body: its own report, on the ragdoll it
			# sees ([method _predict_melee_corpse]).
			if melee and _melee_client_reports():
				return true
			# A blow on a body already down: blood only, at the contact on
			# its ragdoll (a shape hit carries no point of its own).
			var bone := hit.get("collider") as Node3D
			if not hit.has("position") and bone != null:
				point = bone.global_position
			if melee:
				point = contact
				Damage.arm_melee(victim, contact, contact - origin)
			(victim as Npc).apply_corpse_hit(bone, point, point - origin, item,
				origin.distance_to(point), item.damage * scale)
			Damage.disarm_melee()
			return true
		Dismember.arm_item(item, point, origin.distance_to(point))
		if melee:
			Damage.arm_melee(victim, contact, contact - origin)
		(victim as Npc).apply_player_hit(_player.peer_id, item.damage * scale, origin, item.knockback, shot_dir)
		Damage.disarm_melee()
		Dismember.disarm()
		return true
	if victim is Player:
		var player := victim as Player
		if player != _player:
			if melee and player.is_dead() and not player.is_downed():
				# A crewmate's body: as a round on it ([method Projectile._impact]);
				# a downed one still takes friendly fire below.
				if _melee_client_reports():
					return true
				Damage.arm_melee(victim, contact, contact - origin)
				player.apply_corpse_hit(hit.get("collider"), contact, contact - origin, item,
					origin.distance_to(contact), item.damage * scale)
				Damage.disarm_melee()
			elif Net.friendly_fire:
				_struck_person = true
				Dismember.arm_item(item, point, origin.distance_to(point))
				if melee:
					Damage.arm_melee(victim, contact, contact - origin)
				player.apply_hit(item.damage * scale, origin, item.knockback, shot_dir, &"player")
				Damage.disarm_melee()
				Dismember.disarm()
			return true
		return false
	return _shove_body(hit, item, origin, scale)


func _shove_body(hit: Dictionary, item: ItemData, origin: Vector3, scale: float) -> bool:
	var body := hit.get("collider") as RigidBody3D
	if body == null or not is_instance_valid(body):
		return false
	if body.freeze:
		return false
	var point: Vector3 = hit.get("position", body.global_position)
	var dir := (point - origin)
	if dir.length_squared() < 0.0001:
		dir = -_player.global_basis.z
	dir = dir.normalized()
	var impulse := dir * item.knockback * 0.55 * scale + Vector3.UP * 1.2
	body.apply_impulse(impulse, point - body.global_position)
	return true


func _trace(from: Vector3, to: Vector3) -> Dictionary:
	var world := _player.get_world_3d()
	if world == null:
		return {}
	var params := PhysicsRayQueryParameters3D.create(from, to)
	params.collision_mask = HIT_MASK
	params.exclude = [_player.get_rid()]
	params.collide_with_areas = false
	params.collide_with_bodies = true
	return world.direct_space_state.intersect_ray(params)


## [param forward] turned off by up to [param degrees], the cone's half-angle
## ([member ItemData.spread_degrees]), spread evenly over the disc the cone
## cuts: the shotgun's 1.06 puts every pellet in a 40 in circle at 30 yd.
## (It used to pick yaw and pitch each up to that angle: a square twice as
## wide as the number read.)
static func spread_dir(forward: Vector3, degrees: float) -> Vector3:
	if degrees <= 0.05:
		return forward
	var right := forward.cross(Vector3.UP)
	if right.length_squared() < 0.0001:
		right = forward.cross(Vector3.RIGHT)
	right = right.normalized()
	var up := right.cross(forward).normalized()
	var r := tan(deg_to_rad(degrees)) * sqrt(randf())
	var a := randf() * TAU
	return (forward + right * (cos(a) * r) + up * (sin(a) * r)).normalized()


func _now() -> float:
	return Time.get_ticks_msec() * 0.001


## When the next shot may go after one at [param now]. A shot that went out
## within a tick or frame of being due ([constant TICK_CARRY_MAX]; physics
## ticks that share a frame read one clock), or a client's that came early
## ([constant REMOTE_SLACK]), counts from when it was due, so held fire keeps
## the cooldown's average; otherwise from [param now].
func _next_ready(now: float, cooldown: float) -> float:
	var carry := clampf(maxf(get_process_delta_time(), get_physics_process_delta_time()),
		1.0 / 60.0, TICK_CARRY_MAX) + 0.002
	var from := now
	if _ready_at > now or now - _ready_at <= carry:
		from = _ready_at
	return from + maxf(0.05, cooldown)


@rpc("any_peer", "call_local", "reliable")
func _fx(kind: StringName, hit: bool, item_id: String) -> void:
	if not NetUtil.from_server(self):
		return
	if _player == null:
		return
	match kind:
		&"melee_land":
			# A knife's blow, landed on its strike frame ([method _server_melee_late]).
			if hit:
				Sfx.play_at(&"melee_hit", _player, -8.0, randf_range(0.9, 1.1))
		&"melee", &"melee_swing":
			var id := StringName(item_id)
			if not _player.is_local and _player.character != null:
				_player.character.play_melee_attack(id)
			Sfx.play_at(&"melee_whoosh", _player, -12.0, randf_range(0.92, 1.08))
			if hit:
				# The damage is already in (the click tick); the thud waits for
				# the fist / blade to land in the third-person clip.
				var wait := CharacterVisual.melee_hit_seconds(id)
				if wait <= 0.0:
					Sfx.play_at(&"melee_hit", _player, -8.0, randf_range(0.9, 1.1))
				else:
					get_tree().create_timer(wait).timeout.connect(func() -> void:
						if is_instance_valid(_player):
							Sfx.play_at(&"melee_hit", _player, -8.0, randf_range(0.9, 1.1)))
		&"pistol", &"rifle":
			if kind == &"rifle":
				Sfx.play_at(&"rifle", _player, RIFLE_DB, randf_range(RIFLE_PITCH.x, RIFLE_PITCH.y), 25.0, 4.0,
					RIFLE_MAX_DB)
			else:
				Sfx.play_at(&"gunshot", _player, -12.0, randf_range(0.9, 1.1))
			_flash(0.9)
			if _player.character != null:
				_player.character.play_weapon_fire()
				_player.character.puff_held_muzzle()
		&"shotgun":
			Sfx.play_at(&"shotgun", _player, -8.0, randf_range(0.9, 1.02))
			_flash(1.6)
			if _player.character != null:
				_player.character.play_weapon_fire()
				_player.character.puff_held_muzzle()
		&"empty":
			Sfx.play_at(&"empty_click", _player, -10.0)
			if _player.is_local:
				_player.hand.play_deny()
				UIManager.toast("No ammo.", UIManager.ToastKind.WARN, 1.2)


func _flash(energy: float) -> void:
	if _player.camera == null:
		return
	if _muzzle == null or not is_instance_valid(_muzzle):
		_muzzle = OmniLight3D.new()
		_muzzle.name = "MuzzleFlash"
		_muzzle.light_color = Color(1.0, 0.82, 0.45)
		_muzzle.omni_range = 3.2
		_muzzle.shadow_enabled = false
		_player.camera.add_child(_muzzle)
		_muzzle.position = Vector3(0.12, -0.06, -0.35)
	if _player.hand != null and _player.hand.has_muzzle():
		_muzzle.global_position = _player.hand.muzzle_point()
	_muzzle.light_energy = energy
	_muzzle.visible = true
	var t := get_tree().create_timer(0.05)
	t.timeout.connect(func() -> void:
		if is_instance_valid(_muzzle):
			_muzzle.visible = false)
