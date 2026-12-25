class_name SkateController
extends Node

## Riding the skateboard (an item with [constant ItemData.UseAction.RIDE],
## `skateboard`, in the selected quick slot).
##
## LMB (use) steps on, on the street or in mid-jump (straight into the air
## with the walk's momentum and a small kick, [member mount_boost]): the camera
## eases into a follow camera behind the rider, the body plays the skate clips
## ([CharacterVisual.set_skate], a state machine in [CharacterAnimTree]) with
## the board under the feet. W pushes up to about twice the sprint, A / D
## steer, S drags a foot. Space held crouches (CHARGE) and the release pops an
## ollie, higher the longer it was held ([member SkateBoardStats.ollie_min] to
## [member SkateBoardStats.ollie_max] over [constant CharacterVisual.SKATE_CHARGE_SECONDS]).
## Each board item rides its own way ([member ItemData.board]: top speed,
## push, roll, brake, turning, lean, ollie, deck height and wheels); the
## board under the feet is the one in the quick slot, on every peer
## ([method board_stats]).
## Slopes speed the board up or slow it down and the rider stands square to
## them; the rear wheels leave a faint trail on the street ([SkateTrail]).
## LMB again or crouch steps off and eases the camera back. Anything else that
## takes the body (a car, a seat, a hit, a ragdoll, death, a window or the
## phone, another slot, holstering) ends the ride on the spot ([method guard]).
## Riding into people at [member knock_min_speed] or more knocks them over
## (the car hit's ragdoll, no damage, no crime) and slows the board
## ([method _strike_people], decided by the host in [method _server_knock]).
##
## Movement is client-authoritative like walking: the owner simulates the board
## here ([method simulate], called by [method Player._physics_process] instead
## of the walk) and streams it through the player `Sync` (`net_position`,
## `net_yaw` and `net_skate` = state, board speed, lean). Every peer feeds
## `net_skate` to its copy of the body; the street's slope under a remote rider
## comes from one ray down per tick ([method observe]) and the trail from the
## same stream, so nothing else is sent. The host only checks the rider holds a
## board ([method _physics_process]). Nothing is saved: a loaded game never rides.
##
## [b]Kickflip.[/b] `skate_flip` in the air starts FLIP: the board turns once
## under the feet and is caught at [constant FLIP_CATCH]; touching down before
## that is a bail ([method _server_bail], the rider's ragdoll).

## Values travel in `net_skate.x`: append, never reorder.
enum State { OFF, IDLE, PUSH, JUMP, AIR, LAND, CHARGE, FLIP }

## Animation state per [enum State] ([constant CharacterVisual.SKATE_CLIPS];
## `charge` is the jump clip held at the knee bend).
const STATE_NAMES: Array[StringName] = [&"", &"idle", &"push", &"jump", &"air", &"land", &"charge",
	&"flip"]
const ITEM_ID := &"skateboard"
const CameraClip := preload("res://scripts/core/camera_clip.gd")

## The board's own numbers ([SkateBoardStats]: top speed, push, roll, brake,
## turning, ollie) come from the item ridden ([member stats], read on
## [method step_on]); these are shared by every board.
@export_group("Speed")
## Kicks stay strong until close to the top: push force times
## (1 - (speed / [member SkateBoardStats.top_speed])^this).
@export var push_curve := 6.0
## Holding W at this share of the top speed the rider stops kicking and
## rides (idle stance) until the board is back under [member cruise_resume].
@export_range(0.5, 1.0, 0.01) var cruise_above := 0.95
@export_range(0.5, 1.0, 0.01) var cruise_resume := 0.86
## Extra slow-down at full steer, per m/s of speed (hard carves bleed speed).
@export var steer_scrub := 0.09
## Rolling backwards after a bounce never goes faster than this.
@export var max_back_speed := 2.2

@export_group("Steering")
## Share of the turn rate in the air.
@export var air_turn := 0.35

@export_group("Jump")
## Stepping on in mid-jump adds this to the walk's speed (m/s).
@export var mount_boost := 1.6
## Kerbs, not stairs.
@export var step_height := 0.22

@export_group("Walls")
## m/s into a wall before the board kicks back instead of just stopping.
@export var bounce_min := 1.4
@export_range(0.0, 1.0, 0.05) var bounce := 0.3

@export_group("Knock")
## Riding into a person at this board speed (m/s; 18 km/h, the speed a car
## starts throwing bodies, [constant Vehicle.LAUNCH_MIN_SPEED]) or more knocks
## them into a ragdoll ([method _strike_people]); slower, the board rolls
## through them as before.
@export var knock_min_speed := 5.0
## The knock is at its strongest from this board speed (m/s).
@export var knock_full_speed := 17.0
## Share of the board speed kept after each body: at a street deck's top a
## line of people goes down two or three deep before the board is too slow.
@export_range(0.0, 1.0, 0.05) var knock_keep := 0.7
## At this board speed or more the rider goes down too (a bail: the player
## ragdoll, [constant BAIL_SECONDS]). Only longboards and downhills get there.
@export var bail_speed := 15.0

@export_group("Camera")
@export var cam_distance := 3.2
@export var cam_look_height := 1.3
## Down-tilt of the follow camera at rest (rad).
@export var cam_pitch := 0.3
## The camera sits a little right of the board's line, so the deck reads.
@export var cam_side := 0.6
## How fast the camera swings in behind a turning board (1/s), and the extra
## at the board's top speed. The arm also grows by [member cam_speed_pull] there.
@export var cam_follow := 4.0
@export var cam_follow_fast := 2.5
@export var cam_speed_pull := 0.9
@export var cam_blend_seconds := 0.45
## A mouse / right stick orbit drifts back behind the rider after this long.
@export var orbit_return_after := 1.4
@export var orbit_return_rate := 2.2

## Skate_Jump: the tail pops at frames 10-11 (take-off), the clip is 18 frames.
const POP_TIME := 10.5 / 30.0
const JUMP_SECONDS := 18.0 / 30.0
## Skate_Land: 16 frames; the wheels touch at frame 4, so it starts that long
## before the predicted touchdown (the board drops 15 cm in frames 0-4).
const LAND_SECONDS := 16.0 / 30.0
const LAND_LEAD := 4.0 / 30.0
## Rolling off a kerb only reads as air after this long off the ground.
const AIR_AFTER := 0.2
## Without a skate rig (no clips), the push foot is down this share of a
## 1.2 s cycle.
const FALLBACK_CYCLE := 1.2
## Lean reaches full steer at this speed (m/s).
const LEAN_FULL_SPEED := 2.5
## The host lets a rider without a board in hand ride this long (sync lag).
const SERVER_GRACE := 0.75
## What a remote rider's slope ray hits (World, PlacedProp).
const REMOTE_GROUND_MASK := 1 | 16
## Skate_Land on a touchdown from the air: random pitch in this range, louder
## the harder the drop ([method _touch_down]; remote peers hear the middle).
const LAND_PITCH := Vector2(0.93, 1.05)
const LAND_DB := -8.0
const LAND_DB_IMPACT := 5.0
## The same clip pitched up for the ollie pop: a short, high tail clack.
const POP_PITCH := Vector2(1.32, 1.45)
const POP_DB := -10.0
## Board sounds carry this far: the rider hears them from the chase camera
## 3.8-4.7 m off the feet, which at this unit size costs no distance gain
## (about 6 dB over walking footsteps; [method play_land]).
const SOUND_UNIT_SIZE := 6.0
const SOUND_RANGE := 30.0
## Who the rider's sweep finds: players and NPCs ([method _strike_people]).
const KNOCK_MASK := 2 | 4
## The sweep: a body-sized capsule, its centre this high over the feet and
## this far ahead of them (plus one tick of travel).
const KNOCK_RADIUS := 0.35
const KNOCK_HEIGHT := 1.5
const KNOCK_UP := 0.85
const KNOCK_AHEAD := 0.3
## One body is not struck again by the same rider for this long (ms; it is
## down by then, and getting up).
const KNOCK_COOL_MS := 1500
## Seconds a knocked NPC / player stays down (a car: 4 / 3.2 s).
const KNOCK_NPC_SECONDS := 3.0
const KNOCK_PLAYER_SECONDS := 2.0
## Torso shove (the ragdoll's `body` bone, [method CharacterVisual.apply_ragdoll_impulse])
## along the board and up, at [member knock_min_speed] and [member knock_full_speed];
## a car's slow knock-down is 26-68 along, 8-18 up.
const KNOCK_ALONG := Vector2(28.0, 56.0)
const KNOCK_LIFT := Vector2(7.0, 13.0)
## Host: a client's hit counts only within this of the rider's copy (m; its
## stream runs a little behind).
const KNOCK_REACH := 4.5
## The bail: the rider's ragdoll, thrown on along the board.
const BAIL_SECONDS := 2.0
const BAIL_ALONG := 36.0
const BAIL_LIFT := 12.0
## Skate_Kickflip: 21 frames; the board is back under the feet at frame 14.
const FLIP_SECONDS := 21.0 / 30.0
const FLIP_CATCH := 14.0 / 30.0
## The flip key counts for this long before the board is in the air.
const FLIP_BUFFER := 0.2
## A missed kickflip: the rider's ragdoll, thrown on along the board.
const FLIP_BAIL_SECONDS := 1.6
const FLIP_BAIL_ALONG := Vector2(6.0, 26.0)
const FLIP_BAIL_LIFT := 5.0
## The host takes one bail per rider per this long (ms).
const BAIL_COOL_MS := 1000

var _player: Player
## The board ridden now (owner; set on [method step_on] from the quick slot).
var stats: SkateBoardStats = SkateBoardStats.street()
var _state := State.OFF
## Signed speed along the board (m/s; negative rolls backwards).
var _speed := 0.0
var _state_time := 0.0
var _popped := false
var _air_time := 0.0
var _fall_speed := 0.0
var _lean := 0.0
var _fallback_phase := 0.0
## Riding with W held but not kicking (near the board's top speed).
var _cruising := false
## The ollie being popped: take-off speed, and the seconds of Skate_Jump the
## charge already played (the pop comes that much sooner).
var _ollie_speed := 0.0
var _jump_from := 0.0
## World up of the street under the board, smoothed (UP in the air).
var _ground := Vector3.UP
var _trail: SkateTrail

var _cam_blend := 0.0
var _cam_yaw := 0.0
var _cam_arm := -1.0
var _orbit_yaw := 0.0
var _orbit_pitch := 0.0
var _orbit_idle := 0.0
var _body_shown := false
var _server_mismatch := 0.0
## Remote bodies: the last state seen in `net_skate` (sounds on a change).
var _seen_state := State.OFF
## Owner: instance id -> msec until that body can be struck again; the host
## keeps its own for this rider ([method _server_knock]).
var _knock_cool: Dictionary = {}
var _knock_cool_srv: Dictionary = {}
var _knock_params: PhysicsShapeQueryParameters3D
## Bodies this rider knocked (owner side), for the smoke test.
var knocks := 0
## Seconds left of a pressed flip key.
var _flip_wanted := 0.0
var _bail_cool_srv := 0
## Owner side counts, for the smoke test and probes.
var flips := 0
var bails := 0


func setup(player: Player) -> void:
	_player = player
	process_mode = Node.PROCESS_MODE_INHERIT
	set_process(player.is_local)


# --------------------------------------------------------------------------
# State
# --------------------------------------------------------------------------

func is_riding() -> bool:
	return _state != State.OFF


func state() -> State:
	return _state


func state_name() -> StringName:
	return STATE_NAMES[_state]


func speed() -> float:
	return _speed


## The skate camera owns the view (riding, or easing back after).
func owns_camera() -> bool:
	return _cam_blend > 0.0


## The third-person body shows (riding, or the camera still well behind).
func shows_body() -> bool:
	return is_riding() or _cam_blend > 0.25


## The animation state of a replicated `net_skate` value.
static func state_of(net: Vector3) -> StringName:
	return STATE_NAMES[clampi(roundi(net.x), 0, STATE_NAMES.size() - 1)]


## The local player's selected quick slot holds a board, out of the pocket.
func board_in_hand() -> bool:
	var p := _player
	if p == null or p.inventory == null or p.is_weapon_holstered():
		return false
	var item := p.inventory.selected_item()
	return item != null and item.is_rideable()


## The board this body shows under the feet: the owner's rides [member stats]
## (from the quick slot when it stepped on); everyone else's comes from the
## replicated `held_item_id`, so a crewmate sees the board in the rider's hand.
func board_stats() -> SkateBoardStats:
	if _player != null and _player.is_local:
		return stats
	var held := ItemDB.get_item(_player.held_item_id) if _player != null else null
	return held.board_stats() if held != null and held.is_rideable() else stats


## The quick slot's board, or the street deck.
func _held_stats() -> SkateBoardStats:
	var p := _player
	var item := p.inventory.selected_item() if p != null and p.inventory != null else null
	return item.board_stats() if item != null and item.is_rideable() else SkateBoardStats.street()


## Nothing else holds the body: on foot, alive, hands free, no window up.
func can_ride() -> bool:
	var p := _player
	if p == null or not p.is_local or not board_in_hand():
		return false
	if p.is_ragdolling() or p.is_dead() or p.is_in_vehicle() or p.is_sitting():
		return false
	if p.is_drawing_board() or p.is_playing_billiards() or p.is_store_building():
		return false
	if p.is_pushing_cart() or (p.carry != null and p.carry.is_carrying()):
		return false
	if p.is_inventory_view() or p.is_lockpick_view() or p.is_craft_view() or p.is_dressing_view():
		return false
	if p.noclip or p.net_carried_by != 0:
		return false
	if p.phone != null and p.phone.is_raised():
		return false
	return UIManager.gameplay_has_focus()


# --------------------------------------------------------------------------
# Input
# --------------------------------------------------------------------------

## LMB with the board selected (from [method Player._request_use]): step on.
func handle_use() -> bool:
	if is_riding() or not board_in_hand():
		return false
	if not can_ride():
		return true
	step_on()
	return true


## Keys while riding (from [method Player._unhandled_input]). True when used.
func handle_input(event: InputEvent) -> bool:
	if not is_riding() or not UIManager.gameplay_has_focus():
		return false
	if event.is_action_pressed(&"use_item") or event.is_action_pressed(&"crouch"):
		step_off()
		return true
	if event.is_action_pressed(&"skate_flip"):
		_flip_wanted = FLIP_BUFFER
		return true
	# No camera views, aiming, drops or builds from the board.
	for action: StringName in [&"toggle_camera", &"alt_use_item", &"drop_item", &"toggle_build",
			&"drag_body", &"reload"]:
		if event.is_action_pressed(action):
			return true
	return false


## Mouse / right stick while the skate camera is up: orbit it.
func look(relative: Vector2, sens: float, invert: bool) -> void:
	_orbit_yaw = wrapf(_orbit_yaw - relative.x * sens, -PI, PI)
	var dir := -1.0 if invert else 1.0
	_orbit_pitch = clampf(_orbit_pitch + relative.y * sens * dir, -0.35, 0.9)
	_orbit_idle = 0.0


## HUD key prompts while riding ([method Hud._update_input_hints]): the trick
## key and the way off (the riding keys are the walking keys).
func hint_rows() -> Array:
	return [["skate_flip", "Kickflip"], ["use_item", "Step off"]]


# --------------------------------------------------------------------------
# On / off
# --------------------------------------------------------------------------

func step_on() -> void:
	var p := _player
	if is_riding() or p == null:
		return
	p._set_crouching(false)
	var airborne := not p.is_on_floor()
	var planar := Vector3(p.velocity.x, 0.0, p.velocity.z)
	if airborne and planar.length() > 1.0 and planar.normalized().dot(_forward()) > -0.2:
		# Jumping on: the board lands under the feet along the way they fly.
		p.rotation.y = atan2(-planar.x, -planar.z)
	stats = _held_stats()
	var forward := _forward()
	# Step on at a walk and keep it.
	_speed = clampf(planar.dot(forward), 0.0, stats.top_speed)
	_air_time = 0.0
	_fall_speed = 0.0
	_cruising = false
	_ground = Vector3.UP
	# The board takes the fall from here: walking on again later must not
	# play the foot landing for a drop the board already landed.
	p._fall_speed = 0.0
	p._was_grounded = true
	_flip_wanted = 0.0
	if airborne:
		# Straight into the air: the momentum and a small kick, down into LAND.
		_speed = minf(_speed + mount_boost, stats.top_speed)
		_set_state(State.AIR)
		_air_time = AIR_AFTER
		_fall_speed = maxf(0.0, -p.velocity.y)
	else:
		_set_state(State.PUSH if _speed > 0.5 else State.IDLE)
	_lean = 0.0
	_fallback_phase = 0.0
	_ensure_trail()
	if _cam_blend <= 0.0:
		_cam_yaw = p.rotation.y
		_cam_arm = -1.0
		_orbit_yaw = 0.0
		_orbit_pitch = 0.0
	_publish()
	Sfx.play_at(&"land", p, -16.0, 1.3)
	_refresh_view()


## Off the board. [param instant]: the camera snaps home now (something else
## takes the view: a car, a ragdoll, a window).
func step_off(instant: bool = false) -> void:
	var p := _player
	if p == null:
		return
	if is_riding():
		var forward := _forward()
		_state = State.OFF
		_speed = clampf(_speed, -p.walk_speed, p.walk_speed)
		p.velocity.x = forward.x * _speed
		p.velocity.z = forward.z * _speed
		_speed = 0.0
		p.net_skate = Vector3.ZERO
		_ground = Vector3.UP
		if p.character != null:
			p.character.set_skate(&"")
			p.character.set_skate_ground(Vector3.UP)
	if instant and _cam_blend > 0.0:
		_cam_blend = 0.0
		_release_camera()
	_refresh_view()


## Every local physics tick: anything that takes the body ends the ride.
func guard() -> void:
	if not is_riding():
		return
	var p := _player
	if p.phone != null and p.phone.is_raised():
		# The phone rides on the camera as it eases home.
		step_off()
	elif _camera_taken() or p.is_sitting() or p.noclip or p.net_carried_by != 0 \
			or not UIManager.gameplay_has_focus():
		# A window or another view takes the camera: home at once.
		step_off(true)
	elif not board_in_hand() or (p.carry != null and p.carry.is_carrying()) or p.is_store_building():
		step_off()


## Another camera owns the view now (a car, a ragdoll, death, a body view).
func _camera_taken() -> bool:
	var p := _player
	return p.is_ragdolling() or p.is_dead() or p.is_in_vehicle() or p.is_inventory_view() \
		or p.is_lockpick_view() or p.is_craft_view() or p.is_dressing_view()


func _set_state(next: State) -> void:
	if next == _state:
		return
	if next != State.JUMP:
		_jump_from = 0.0
		_ollie_speed = stats.ollie_min
	_state = next
	_state_time = 0.0
	_popped = false


# --------------------------------------------------------------------------
# Riding (owner only)
# --------------------------------------------------------------------------

func simulate(delta: float) -> void:
	var p := _player
	var move_focus := UIManager.movement_has_focus()
	var push_in := 0.0
	var brake_in := 0.0
	var steer := 0.0
	if move_focus:
		push_in = Input.get_action_strength(&"move_forward")
		brake_in = Input.get_action_strength(&"move_back")
		steer = Input.get_axis(&"move_left", &"move_right")
	var grounded := p.is_on_floor()
	var gravity := p._gravity * p.gravity_scale
	_flip_wanted = maxf(0.0, _flip_wanted - delta)

	# Steering: the board turns on its trucks, wider the faster it rolls.
	var pace := clampf(absf(_speed) / stats.top_speed, 0.0, 1.0)
	var jump_held := move_focus and Input.is_action_pressed(&"jump")
	var rate := lerpf(stats.turn_rate, stats.turn_rate_fast, pace) if absf(_speed) > 0.35 else stats.turn_still
	if not grounded:
		rate *= air_turn
	var turn := -steer * rate * delta
	p.rotation.y = wrapf(p.rotation.y + turn, -PI, PI)
	var forward := _forward()

	_state_time += delta
	if grounded:
		_air_time = 0.0
		# Near the top the rider stops kicking and rides until it drops a bit.
		if _speed >= stats.top_speed * cruise_above:
			_cruising = true
		elif _speed < stats.top_speed * cruise_resume or push_in <= 0.25:
			_cruising = false
		if _state == State.IDLE or _state == State.PUSH:
			_set_state(State.PUSH if push_in > 0.25 and not _cruising else State.IDLE)
		if _state == State.PUSH and _push_contact(delta):
			var room := maxf(0.0, 1.0 - pow(maxf(_speed, 0.0) / stats.top_speed, push_curve))
			_speed += stats.push_force * push_in * room * delta
		var decel := stats.roll_decel + stats.drag * _speed * _speed + steer_scrub * absf(steer) * absf(_speed)
		if brake_in > 0.25:
			decel += stats.brake_decel * brake_in
		_speed = move_toward(_speed, 0.0, decel * delta)
		# Slopes: gravity along the street speeds the board up downhill and
		# slows it uphill (then rolls it back).
		var down_slope := (Vector3.DOWN * gravity).slide(p.get_floor_normal())
		_speed += down_slope.dot(forward) * delta
		_speed = clampf(_speed, -max_back_speed, maxf(stats.downhill_speed, stats.top_speed))
		# Space held crouches; the release pops (below).
		if move_focus and Input.is_action_just_pressed(&"jump") \
				and (_state == State.IDLE or _state == State.PUSH \
				or (_state == State.LAND and _state_time > LAND_SECONDS * 0.6)):
			_set_state(State.CHARGE)
	else:
		p.velocity.y -= gravity * delta
		_fall_speed = maxf(_fall_speed, -p.velocity.y)
		_air_time += delta
		if (_state == State.IDLE or _state == State.PUSH or _state == State.CHARGE) \
				and _air_time > AIR_AFTER:
			_set_state(State.AIR)

	# Charged ollie: the longer Space was held, the faster the take-off, and
	# the clip plays on from the crouch it holds.
	if _state == State.CHARGE and not jump_held:
		var held := _state_time
		_ollie_speed = lerpf(stats.ollie_min, stats.ollie_max,
			clampf(held / CharacterVisual.SKATE_CHARGE_SECONDS, 0.0, 1.0))
		_jump_from = CharacterVisual.skate_charge_pose(held)
		_set_state(State.JUMP)
	# Ollie: the take-off waits for the tail pop in the clip.
	if _state == State.JUMP:
		if not _popped and _state_time >= POP_TIME - _jump_from:
			_popped = true
			if grounded:
				p.velocity.y = _ollie_speed
				grounded = false
				play_pop(p)
		if _popped and _state_time >= JUMP_SECONDS - _jump_from:
			_set_state(State.AIR)
	# Kickflip: the key, in the air (the pop above leaves the ground this tick).
	if _flip_wanted > 0.0 and not grounded \
			and (_state == State.AIR or (_state == State.JUMP and _popped)):
		_flip_wanted = 0.0
		_set_state(State.FLIP)
		flips += 1
	elif _state == State.FLIP and _state_time >= FLIP_SECONDS:
		_set_state(State.AIR)
	var flying := _state == State.AIR or _state == State.FLIP or (_state == State.JUMP and _popped)
	if flying and p.velocity.y < 0.0 \
			and (_state != State.FLIP or _state_time >= FLIP_CATCH) and _landing_soon(gravity):
		_set_state(State.LAND)

	# Board rolls along its own axis; in the air it keeps its line.
	var planar := forward * _speed
	p.velocity.x = planar.x
	p.velocity.z = planar.z

	var pre := p.velocity
	if grounded:
		StepMover.try_step(p, delta, step_height)
	p.move_and_slide()
	var landed := p.is_on_floor()
	if landed and not grounded and p.velocity.y <= 0.0:
		_touch_down(flying)
		if not is_riding():
			return
	_bounce_off_walls(pre, forward)
	_strike_people(delta)
	if _state == State.LAND and _state_time >= LAND_SECONDS and landed:
		_set_state(State.PUSH if push_in > 0.25 else State.IDLE)
	elif _state == State.LAND and not landed and _state_time > LAND_LEAD + 0.2:
		# The ground fell away under a predicted landing (an edge): still flying.
		_set_state(State.AIR)

	_lean = clampf(steer * clampf(absf(_speed) / LEAN_FULL_SPEED, 0.0, 1.0), -1.0, 1.0) \
		if landed else _lean * 0.9
	_set_ground(p.get_floor_normal() if landed else Vector3.UP, delta)
	if p.head != null:
		p.head.position = Vector3.ZERO
		p.head.rotation = Vector3.ZERO
	p._tick_footsteps(0.0, false)
	p.net_position = p.global_position
	p.net_yaw = p.rotation.y
	p.net_pitch = 0.0
	p.net_look_yaw = 0.0
	p.net_state = Player.MoveState.IDLE if landed else Player.MoveState.AIR
	_publish()
	p._apply_character_move(0.0)
	p._sync_look_aim(delta)


func _publish() -> void:
	var p := _player
	p.net_skate = Vector3(float(_state), snappedf(_speed, 0.1), snappedf(_lean, 0.02)) \
		if is_riding() else Vector3.ZERO
	if p.character != null:
		if is_riding():
			p.character.set_skate_board(stats)
		p.character.set_skate(state_of(p.net_skate), p.net_skate.y, p.net_skate.z)


func _forward() -> Vector3:
	var f := -_player.global_basis.z
	f.y = 0.0
	return f.normalized() if f.length_squared() > 0.0001 else Vector3.FORWARD


## The street's up under the board, smoothed a little so a seam or a kerb
## edge does not flick the rider; the body eases the rest of the way.
func _set_ground(normal: Vector3, delta: float) -> void:
	if normal.dot(Vector3.UP) < 0.5:
		normal = Vector3.UP
	_ground = _ground.lerp(normal, 1.0 - exp(-18.0 * delta)).normalized() \
		if normal != Vector3.UP else Vector3.UP
	if _player.character != null:
		_player.character.set_skate_ground(_ground)


## The rear wheels' trail, made the first time this body rides (every peer).
func _ensure_trail() -> void:
	if _trail != null and is_instance_valid(_trail):
		_trail.wake()
		return
	_trail = SkateTrail.new()
	_trail.name = "Trail"
	add_child(_trail)
	_trail.setup(self)


## The board the trail leaves from: rolling on the street ([member Player.net_state]
## is not AIR) at [constant SkateTrail.MIN_SPEED] or more; else null.
func trail_board() -> Node3D:
	var p := _player
	if p == null or p.character == null or p.net_skate.x < 0.5:
		return null
	if p.net_state == Player.MoveState.AIR or absf(p.net_skate.y) < SkateTrail.MIN_SPEED:
		return null
	return p.character.skate_board()


## Board speed in m/s from the stream (every peer).
func trail_speed() -> float:
	return _player.net_skate.y if _player != null else 0.0


## The way the board rolls (world, flat).
func travel_dir() -> Vector3:
	return _forward() * (-1.0 if trail_speed() < 0.0 else 1.0)


## This body rides (the trail keeps watching while it does).
func trail_board_possible() -> bool:
	return _player != null and _player.net_skate.x > 0.5


func trail() -> SkateTrail:
	return _trail if _trail != null and is_instance_valid(_trail) else null


## The push clip's foot is on the street (the rig says so; without a skate
## rig a fixed cycle stands in).
func _push_contact(delta: float) -> bool:
	var visual := _player.character
	if visual != null and visual.has_skate():
		return visual.skate_push_contact()
	_fallback_phase = fmod(_fallback_phase + delta, FALLBACK_CYCLE)
	return _fallback_phase < CharacterVisual.SKATE_PUSH_CONTACT_END


## Falling and the ground is closer than [constant LAND_LEAD] of fall.
func _landing_soon(gravity: float) -> bool:
	var p := _player
	var vy := -p.velocity.y
	var reach := vy * LAND_LEAD + 0.5 * gravity * LAND_LEAD * LAND_LEAD + 0.05
	var from := p.global_position + Vector3.UP * 0.05
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * reach,
		p.collision_mask, [p.get_rid()])
	return not p.get_world_3d().direct_space_state.intersect_ray(query).is_empty()


func _touch_down(flying: bool) -> void:
	var p := _player
	var impact := clampf(_fall_speed / 9.0, 0.0, 1.6)
	_fall_speed = 0.0
	if _state == State.FLIP and _state_time < FLIP_CATCH:
		# The board is still turning: no deck under the feet.
		_bail()
		return
	if flying and _state != State.LAND:
		# Not predicted: land now, a few frames into the clip.
		_set_state(State.LAND)
		_state_time = LAND_LEAD
	if _state == State.LAND:
		# Down from the air (an ollie, a drop past AIR_AFTER): the board lands.
		play_land(p, impact)
	elif impact > 0.12:
		# Rolled off a kerb: the small thump, not a landing.
		Sfx.play_at(&"land", p, -14.0 + impact * 6.0, 1.1)


## Glancing hits slide along the wall (the speed left is what still points
## down the board); head-on above [member bounce_min] kicks the board back.
func _bounce_off_walls(pre: Vector3, forward: Vector3) -> void:
	var p := _player
	var flat_pre := Vector3(pre.x, 0.0, pre.z)
	var kick := 0.0
	var walls := 0
	for i in p.get_slide_collision_count():
		var hit := p.get_slide_collision(i)
		var n := hit.get_normal()
		n.y = 0.0
		if n.length_squared() < 0.25:
			continue
		n = n.normalized()
		walls += 1
		var into := -flat_pre.dot(n)
		if into > bounce_min and -forward.dot(n) > 0.6:
			kick = maxf(kick, into * bounce)
	var along := Vector3(p.velocity.x, 0.0, p.velocity.z).dot(forward)
	if kick > 0.0:
		_speed = -kick if _speed >= 0.0 else kick
		Sfx.play_at(&"land", p, -10.0, 0.8)
		if p.head != null:
			p.head.add_trauma(0.25)
	elif walls > 0 and absf(along) < absf(_speed):
		_speed = along


# --------------------------------------------------------------------------
# Camera (owner, rendered frames)
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	var p := _player
	if p == null or not p.is_local:
		return
	var goal := 1.0 if is_riding() else 0.0
	if _cam_blend == goal and goal == 0.0:
		return
	if not is_riding() and _camera_taken():
		# Easing home when a car or a window took the view: let it have it.
		_cam_blend = 0.0
		_cam_arm = -1.0
		_refresh_view()
		return
	_cam_blend = move_toward(_cam_blend, goal, delta / maxf(cam_blend_seconds, 0.05))
	if _cam_blend <= 0.0:
		_release_camera()
		_refresh_view()
		return
	_apply_camera(delta)
	if shows_body() != _body_shown:
		_refresh_view()


func _apply_camera(delta: float) -> void:
	var p := _player
	var cam := p.camera
	if cam == null or not cam.is_inside_tree():
		return
	# Home: where the normal camera would be this frame.
	cam.transform = Transform3D.IDENTITY
	if p.is_third_person():
		p._apply_third_person_camera()
	var home := cam.global_transform
	# Follow: trails the board's heading, the orbit on top drifts back.
	var pace := clampf(absf(_speed) / stats.top_speed, 0.0, 1.0)
	_cam_yaw = lerp_angle(_cam_yaw, p.rotation.y, 1.0 - exp(-(cam_follow + cam_follow_fast * pace) * delta))
	_orbit_idle += delta
	if _orbit_idle > orbit_return_after:
		var k := 1.0 - exp(-orbit_return_rate * delta)
		_orbit_yaw = lerp_angle(_orbit_yaw, 0.0, k)
		_orbit_pitch = lerpf(_orbit_pitch, 0.0, k)
	var target := p.global_position + Vector3.UP * cam_look_height
	var pitch := cam_pitch + _orbit_pitch
	var orbit := Basis.from_euler(Vector3(-pitch, _cam_yaw + _orbit_yaw, 0.0))
	var arm := cam_distance + cam_speed_pull * pace
	var back := (orbit * Vector3.BACK * arm + orbit.x * cam_side).normalized()
	var desired := target + back * arm
	var excluded: Array[RID] = [p.get_rid()]
	if p.character != null:
		excluded.append_array(p.character.physical_rids())
	var clipped := CameraClip.clip_arm(p.get_world_3d().direct_space_state, target, desired,
		excluded, 0.55, 0.2)
	_cam_arm = CameraClip.smooth_length(_cam_arm, target.distance_to(clipped), delta)
	var from := target + back * _cam_arm
	var chase := Transform3D(Basis.looking_at(target - from, Vector3.UP), from)
	var w := smoothstep(0.0, 1.0, _cam_blend)
	cam.global_transform = home.interpolate_with(chase, w)


func _release_camera() -> void:
	var p := _player
	if p == null or p.camera == null:
		return
	p.camera.transform = Transform3D.IDENTITY
	_cam_arm = -1.0
	if not p.is_in_vehicle() and not p.is_dead() and not p.is_ragdolling():
		p._apply_active_camera()


func _refresh_view() -> void:
	_body_shown = shows_body()
	if _player != null and _player.is_local:
		_player._apply_view_mode()


## Other peers' copies, every tick they follow the stream: the pop and the
## touchdown are heard where the rider is, the body stands square to the
## street under it (one short ray down while it rolls), the trail runs.
func observe(net: Vector3) -> void:
	var seen := clampi(roundi(net.x), 0, State.FLIP) as State
	if seen != State.OFF and _player.character != null:
		# The board in the rider's hand rides under the feet.
		_player.character.set_skate_board(board_stats())
		var n := Vector3.UP
		if _player.net_state != Player.MoveState.AIR:
			var from := _player.global_position + Vector3.UP * 0.4
			var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 0.8,
				REMOTE_GROUND_MASK, [_player.get_rid()])
			var hit := _player.get_world_3d().direct_space_state.intersect_ray(query)
			if not hit.is_empty():
				n = hit.normal
		_set_ground(n, get_physics_process_delta_time())
		if _seen_state == State.OFF:
			_ensure_trail()
	elif _seen_state != State.OFF:
		_ground = Vector3.UP
		if _player.character != null:
			_player.character.set_skate_ground(Vector3.UP)
	if seen == _seen_state:
		return
	if seen == State.JUMP:
		play_pop(_player)
	elif seen == State.LAND:
		play_land(_player, 0.5)
	_seen_state = seen


## Skate_Land at [param at] for a touchdown ([param impact] 0..1.6, the fall
## speed over 9 m/s), random pitch in [constant LAND_PITCH].
static func play_land(at: Node3D, impact: float) -> AudioStreamPlayer3D:
	return Sfx.play_at(&"skate_land", at, LAND_DB + clampf(impact, 0.0, 1.0) * LAND_DB_IMPACT,
		randf_range(LAND_PITCH.x, LAND_PITCH.y), SOUND_RANGE, SOUND_UNIT_SIZE)


## The ollie pop: Skate_Land pitched up ([constant POP_PITCH]).
static func play_pop(at: Node3D) -> AudioStreamPlayer3D:
	return Sfx.play_at(&"skate_land", at, POP_DB, randf_range(POP_PITCH.x, POP_PITCH.y),
		SOUND_RANGE, SOUND_UNIT_SIZE)


# --------------------------------------------------------------------------
# Knocking people over
# --------------------------------------------------------------------------

## Owner, every riding tick at [member knock_min_speed] or more: a capsule
## sweep just ahead of the rider finds NPCs and players in the board's path
## (riders pass through people, as on foot). Each one not struck in the last
## [constant KNOCK_COOL_MS] costs the board [member knock_keep] of its speed
## here at once (movement is the owner's) and is sent to the host, who decides
## the knock ([method _server_knock]).
func _strike_people(delta: float) -> void:
	if _speed < knock_min_speed:
		return
	var p := _player
	var space := p.get_world_3d().direct_space_state
	if space == null:
		return
	if _knock_params == null:
		var shape := CapsuleShape3D.new()
		shape.radius = KNOCK_RADIUS
		shape.height = KNOCK_HEIGHT
		_knock_params = PhysicsShapeQueryParameters3D.new()
		_knock_params.shape = shape
		_knock_params.collision_mask = KNOCK_MASK
		_knock_params.collide_with_areas = false
		_knock_params.exclude = [p.get_rid()]
	var forward := _forward()
	_knock_params.transform = Transform3D(Basis.IDENTITY,
		p.global_position + Vector3.UP * KNOCK_UP + forward * (KNOCK_AHEAD + _speed * delta))
	var now := Time.get_ticks_msec()
	for hit: Dictionary in space.intersect_shape(_knock_params, 8):
		var body := Damage.victim_of(hit.get("collider"))
		if body == null or body == p or not _knockable(body):
			continue
		if (body.global_position - p.global_position).dot(forward) < -0.1:
			continue
		var id := body.get_instance_id()
		if int(_knock_cool.get(id, 0)) > now:
			continue
		if _speed < knock_min_speed:
			break
		if _knock_cool.size() > 16:
			for old: int in _knock_cool.keys():
				if int(_knock_cool[old]) <= now:
					_knock_cool.erase(old)
		_knock_cool[id] = now + KNOCK_COOL_MS
		var at_speed := _speed
		_speed *= knock_keep
		knocks += 1
		if p.head != null:
			p.head.add_trauma(0.3)
		if NetUtil.is_server(self):
			_server_knock(body, at_speed, forward)
		else:
			_rpc_request_knock.rpc_id(NetUtil.SERVER_ID, body.get_path(), at_speed, forward)


## Standing, alive, on foot: a body the board can knock (owner and host).
static func _knockable(body: Node3D) -> bool:
	if body is Npc:
		var npc := body as Npc
		return not npc.is_dead() and not npc.is_ragdolling() and npc.net_carried_by == 0 \
			and not npc.is_vacant() and npc.is_visible_in_tree()
	if body is Player:
		var other := body as Player
		return not other.is_dead() and not other.is_downed() and not other.is_ragdolling() \
			and not other.is_in_vehicle() and other.net_carried_by == 0 and not other.noclip
	return false


## NPCs a board only staggers (the hit bone kicks, [method CharacterVisual.play_hit_react]):
## the protected ones (gang contacts, Zakaria; no car knocks them either) and
## shop staff the [VendorGuard] keeps on a post, so a counter keeps its keeper.
static func staggers_only(npc: Npc) -> bool:
	return npc.is_protected_npc() or (npc.keeps_post() and npc.post_yaw != INF)


## Torso shove for a knock at [param speed] (m/s) along [param dir].
func knock_impulse(dir: Vector3, speed: float) -> Vector3:
	var t := clampf((speed - knock_min_speed) / maxf(knock_full_speed - knock_min_speed, 0.1), 0.0, 1.0)
	return dir * lerpf(KNOCK_ALONG.x, KNOCK_ALONG.y, t) + Vector3.UP * lerpf(KNOCK_LIFT.x, KNOCK_LIFT.y, t)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_knock(path: NodePath, speed: float, dir: Vector3) -> void:
	if not multiplayer.is_server() or _player == null:
		return
	if multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	_server_knock(get_node_or_null(path) as Node3D, speed, dir)


## Host: this rider struck [param body] at [param speed] (m/s) along [param dir].
## Checked against the host's copy (riding, a board in hand, the claimed speed
## capped by that board, the body in reach, standing), then the car hit's
## path: an NPC ([method Npc.apply_prop_knock], [constant KNOCK_NPC_SECONDS]) or
## a player ([method Player.apply_prop_knock], [constant KNOCK_PLAYER_SECONDS])
## goes down on every peer, no damage and no crime (a car hit is neither);
## [method staggers_only] NPCs only flinch. Body_Hit plays there for everyone,
## and from [member bail_speed] the rider goes down too.
func _server_knock(body: Node3D, speed: float, dir: Vector3) -> void:
	var p := _player
	if p == null or body == null or not is_instance_valid(body) or body == p:
		return
	if not dir.is_finite() or not is_finite(speed) or p.net_skate.x < 0.5 or p.is_ragdolling():
		return
	var held := ItemDB.get_item(p.held_item_id)
	if held == null or not held.is_rideable():
		return
	var board := held.board_stats()
	speed = minf(speed, maxf(board.top_speed, board.downhill_speed) + 1.0)
	if speed < knock_min_speed or not _knockable(body):
		return
	if p.global_position.distance_to(body.global_position) > KNOCK_REACH:
		return
	var now := Time.get_ticks_msec()
	var id := body.get_instance_id()
	if int(_knock_cool_srv.get(id, 0)) > now:
		return
	if _knock_cool_srv.size() > 16:
		for old: int in _knock_cool_srv.keys():
			if int(_knock_cool_srv[old]) <= now:
				_knock_cool_srv.erase(old)
	_knock_cool_srv[id] = now + KNOCK_COOL_MS - 300
	dir.y = 0.0
	dir = dir.normalized() if dir.length_squared() > 0.0001 else -p.global_basis.z
	var from := body.global_position + Vector3.UP * 1.1
	if body is Npc:
		var npc := body as Npc
		if staggers_only(npc):
			if WorldRuntime.current != null:
				WorldRuntime.current._send_hit_react(npc, from, dir)
		else:
			npc.apply_prop_knock(knock_impulse(dir, speed), from, KNOCK_NPC_SECONDS)
	else:
		(body as Player).apply_prop_knock(knock_impulse(dir, speed), from, KNOCK_PLAYER_SECONDS)
	var t := clampf((speed - knock_min_speed) / maxf(knock_full_speed - knock_min_speed, 0.1), 0.0, 1.0)
	_rpc_knock_fx.rpc(body.get_path(), lerpf(Vehicle.BODY_HIT_DB.x, Vehicle.BODY_HIT_DB.y, t))
	if speed >= bail_speed:
		p.apply_prop_knock(dir * BAIL_ALONG + Vector3.UP * BAIL_LIFT, p.global_position + Vector3.UP * 1.0,
			BAIL_SECONDS)


## Every peer: Body_Hit at the struck body (at the rider when this peer does
## not hold that body).
@rpc("any_peer", "call_local", "unreliable")
func _rpc_knock_fx(path: NodePath, volume_db: float) -> void:
	if not NetUtil.from_server(self):
		return
	var body := get_node_or_null(path) as Node3D
	Vehicle.play_body_hit(body if body != null else _player, volume_db)


# --------------------------------------------------------------------------
# Bail (a kickflip landed before the catch)
# --------------------------------------------------------------------------

## Owner: the board was still turning at the touchdown. The host throws the
## rider ([method _server_bail]); the ragdoll ends the ride ([method guard]).
func _bail() -> void:
	bails += 1
	var forward := _forward()
	var at_speed := absf(_speed)
	_set_state(State.LAND)
	_speed *= 0.4
	if _player.head != null:
		_player.head.add_trauma(0.35)
	if NetUtil.is_server(self):
		_server_bail(at_speed, forward)
	else:
		_rpc_request_bail.rpc_id(NetUtil.SERVER_ID, at_speed, forward)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_bail(speed: float, dir: Vector3) -> void:
	if not multiplayer.is_server() or _player == null:
		return
	if multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	_server_bail(speed, dir)


## Host: this rider missed a kickflip at [param speed] (m/s) along [param dir].
## Only the rider itself can ask, only while the host's copy rides a board,
## once per [constant BAIL_COOL_MS]; the claimed speed is capped by the board.
## The player ragdolls for [constant FLIP_BAIL_SECONDS], no damage.
func _server_bail(speed: float, dir: Vector3) -> void:
	var p := _player
	if p == null or not dir.is_finite() or not is_finite(speed):
		return
	if p.net_skate.x < 0.5 or p.is_ragdolling() or p.is_dead():
		return
	var held := ItemDB.get_item(p.held_item_id)
	if held == null or not held.is_rideable():
		return
	var now := Time.get_ticks_msec()
	if now < _bail_cool_srv:
		return
	_bail_cool_srv = now + BAIL_COOL_MS
	var board := held.board_stats()
	var fastest := maxf(board.top_speed, board.downhill_speed)
	speed = clampf(speed, 0.0, fastest + 1.0)
	dir.y = 0.0
	dir = dir.normalized() if dir.length_squared() > 0.0001 else -p.global_basis.z
	var push := lerpf(FLIP_BAIL_ALONG.x, FLIP_BAIL_ALONG.y, clampf(speed / fastest, 0.0, 1.0))
	p.apply_prop_knock(dir * push + Vector3.UP * FLIP_BAIL_LIFT, p.global_position + Vector3.UP * 1.0,
		FLIP_BAIL_SECONDS)


# --------------------------------------------------------------------------
# Host check
# --------------------------------------------------------------------------

## Host, for other players' bodies: a rider whose quick slot no longer holds a
## board (sold it, dropped it, swapped) is told to step off.
func _physics_process(delta: float) -> void:
	var p := _player
	if p == null or p.is_local or not multiplayer.is_server():
		return
	var held := ItemDB.get_item(p.held_item_id)
	if p.net_skate.x < 0.5 or (held != null and held.is_rideable()):
		_server_mismatch = 0.0
		return
	_server_mismatch += delta
	if _server_mismatch >= SERVER_GRACE:
		_server_mismatch = -2.0
		_rpc_step_off.rpc_id(p.peer_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_step_off() -> void:
	if not NetUtil.from_server(_player):
		return
	step_off()
