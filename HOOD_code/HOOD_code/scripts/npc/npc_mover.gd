class_name NpcMover
extends RefCounted

## The one navigation component every [Npc] moves through ([member Npc.nav],
## server side). Street citizens, residents, crews, cops, shop staff, job
## givers, robbers, customers: their AI decides where to go and how fast,
## this walks the body there. No NPC script follows a path of its own.
##
## What the AI calls (each once per simulated tick while it wants the move):
## [codeblock]
## nav.go_to(point, delta, speed)        # pathed walk; true once there
## nav.chase(dest, delta, speed)         # moving goal, other floors included
## nav.hunt(target, dest, delta, speed)  # chase in a pack ([ChaseSpread])
## nav.follow_route(delta)               # the bound sidewalk lane
## nav.flee_from(origin, delta, speed)   # run from a point; true on a new leg
## nav.steer(point, delta, speed, 0.0)   # local steering only, no plan
## nav.glide_to(point, delta, speed)     # the exact last metre onto a mark
## nav.stop(delta) / nav.brake(delta)    # stand / slow down in place
## nav.move(delta)                       # the body's one move per tick
## nav.clear()                           # drop the plan
## nav.adopt(path, goal)                 # walk a path the AI already asked for
## nav.bind_route(lane, offset)          # the lane follow_route walks
## nav.breach_door(delta, speed)         # cops / crews through a shut door
## [/codeblock]
## Speed is m/s per call (the body's walk_speed when <= 0); go_to and steer
## return true on arrival, chase stops inside 0.7 m by itself.
## Feedback for the AI: [method stalled], [method goal_blocked],
## [method goal_stuck], [method blocked_seconds], [member plan_partial].
## What the body may do is asked of it: [method Npc.opens_doors],
## [method Npc.can_breach_doors], [method Npc._nav_layers],
## [method Npc._retarget_flee].
##
## Under those calls: a navmesh plan asked on a worker thread and kept until
## the goal moves ([method follow_plan], budget [method take_budget]),
## detours round furniture and standing cars ([NavObstacles], [NavDetour]),
## doors (keys, breaches), wall steering rays, and the block watchdog
## ([method _watch_block]): a body that makes no headway finds a way round
## with rays, sidesteps, replans or leaves its lane for the navmesh instead
## of walking in place. Loose physics props ([method is_loose]) are never
## walls: a planned walk steps round one when a side is open
## ([method _round_prop]) and a body that walks into one shoves it aside
## ([method _push]).
##
## Cost: nothing here runs for a body that stands, sleeps or coasts between
## thinks. A lane walk casts one ray every half second; a planned walk two
## or three a tick, all through one shared query object. Wall contacts are
## only read when the slide met a wall.

var npc: Npc


func _init(body: Npc) -> void:
	npc = body

## Path-plan units all NPCs may spend per physics frame (see take_budget).
## One unit is roughly one navmesh query (~0.7 ms on the full city mesh).
const PLAN_BUDGET := 4
## Walking with no headway on the current corner for this long means
## something the navmesh does not know about is in the way (a parked car,
## a crowd). Wanderers give up the spot, chasers replan.
const WALK_STALL_SECONDS := 1.6
## A chase goal that drifted less than this keeps the plan it has.
const REPLAN_DRIFT := 0.75
## Close enough to a path corner to aim for the next one, if the next leg is
## clear at shoulder width (see [method _leg_clear]). Navmesh corners sit half
## a metre off walls; skipping them earlier cuts into the wall.
const WAYPOINT_REACH := 0.6
## On the corner: aim for the next one whatever the shoulder rays say.
const WAYPOINT_SNAP := 0.25
## Half the body width for the shoulder rays (capsule radius is 0.32).
const SHOULDER := 0.3
## How far a chasing cop or Harbour Boy will divert to a shut door.
const DOOR_SEEK_RANGE := 16.0
## Close enough to the stand-off point to start the breach ticks.
const DOOR_STAND_RANGE := 0.9
## Key holders ([method Npc.opens_doors]): shut doors on the plan this close get
## opened.
const DOOR_REACH := 1.6
## Seconds to let a door swing clear before walking through.
const DOOR_SWING := 0.45
## Close a door behind once this far past it.
const DOOR_CLEAR := 1.3
const DOOR_SETTLE := 2.5
const DOOR_FORGET := 12.0
## Walks to a fixed spot (a chair, a bed): seconds without getting 0.3 m
## closer before the walker calls it blocked (see [method goal_stuck]).
const GOAL_STUCK_SECONDS := 3.5
## Detours round [NavObstacles] boxes (placed furniture, standing cars): the
## plan is checked this far ahead (m), again on every new leg and every
## [constant DETOUR_RECHECK] s, and within [constant DETOUR_SOON] s of a box
## being filed or moved anywhere (cars stop and go all over the city: that
## must not mean a check every tick).
const DETOUR_LOOK := 6.0
const DETOUR_RECHECK := 0.3
const DETOUR_SOON := 0.1
## A goal no detour reaches is left alone this long (s) before trying again
## ([method goal_blocked] is true meanwhile).
const DETOUR_RETRY := 2.0
## Farthest along the plan or the lane (m) a detour may rejoin it.
const DETOUR_REJOIN_MAX := 18.0
## More detours than this within [constant DETOUR_STREAK_SECONDS] without
## getting anywhere count as no way through.
const DETOUR_STREAK := 6
const DETOUR_STREAK_SECONDS := 3.0
## Sidewalk walkers look this far down their lane (m), every
## [constant ROUTE_LOOK_EVERY] s or when a box is filed.
const ROUTE_LOOK := 5.0
const ROUTE_LOOK_EVERY := 0.25
## Steering rays: chest height sees walls, furniture and cars; the knee ray
## only furniture (see [method probe_clear]).
const CHEST := Vector3(0.0, 0.85, 0.0)
const KNEE := Vector3(0.0, 0.3, 0.0)
const WALL_MASK := 1 | 16 | 128
## Loose props ([method is_loose]) are shoved up to this fast (m/s), a little
## quicker than the walker, and this much to their own side of its line.
## Under [constant WorldProp.RAGDOLL_SPEED], so a pushed barrel never floors
## anyone. A prop takes at most this many kg of push a tick (a 40 kg crate
## gets going over a few ticks).
const PUSH_SPEED_MAX := 2.4
const PUSH_LEAD := 0.5
const PUSH_ASIDE := 0.75
const PUSH_KG_PER_TICK := 14.0
## A prop that did not move when shoved is a wall to this body this long.
const STUBBORN_MSEC := 6000
## Block watchdog ([method _watch_block]): headway is measured over
## BLOCK_WINDOW s; under BLOCK_PROGRESS of the intended distance for
## BLOCK_SECONDS in a row the body is blocked. After BLOCK_TRIES ways round
## in a row the walk reads as stalled.
const BLOCK_WINDOW := 0.4
const BLOCK_PROGRESS := 0.3
const BLOCK_SECONDS := 0.8
const BLOCK_TRIES := 3
const BLOCK_REST_MSEC := 4000
## A pack hunter is only blocked when it touched something upright within
## this many ticks.
const BLOCK_WALL_TICKS := 60
const SIDE_HOPS: Array[float] = [90.0, -90.0, 50.0, -50.0, 130.0, -130.0]
## Bearings tried off a wall ([method _avoid_walls]) and round a loose prop
## ([method _round_prop]: its two sides).
const WALL_HINTS: Array[float] = [28.0, -28.0, 55.0, -55.0, 85.0, -85.0, 125.0, -125.0]
## Half the width kept clear of a prop being stepped round (body 0.32 m),
## and the gap kept between its side and the body's centre on the way round.
const PROP_SHOULDER := 0.42
const PROP_KEEP := 0.47
## No room to step round a prop: straight at it (and through) this long
## before looking for a way round again.
const PROP_SHOVE_MSEC := 1500
## Lanes: the look-ahead ray ([method _probe_lane]) and how far on the lane a
## walk round a blocked stretch rejoins it.
const LANE_PROBE_EVERY := 0.5
const LANE_PROBE_AHEAD := 2.2
const LANE_REJOIN := 6.0
## Full-rate lane walkers look up their nearest lane point every this many
## ticks ([method follow_route]).
const LANE_SNAP_TICKS := 4
## [method _step_up] tests the step from this far (m) back along the walk.
const STEP_BACK := 0.09

static var _plan_frame: int = -1
static var _plan_left: int = 0
## Probe counters (smoke, benches): path-plan units handed out, and the most
## in one physics frame (never over [constant PLAN_BUDGET]).
static var plans_asked := 0
static var plans_worst_frame := 0
## The one ray query every steering ray reuses, and its scratch exclude list.
static var _ray: PhysicsRayQueryParameters3D
static var _skip: Array[RID] = []
static var NO_HIT: Dictionary = {}
## Kill switch: false runs the step test before every walking slide (the
## order before 0.14.22) instead of only on a tick that bumped into something
## ([method _step_up]). Debug: --npc-step-every-tick.
static var step_on_contact := not OS.get_cmdline_user_args().has("--npc-step-every-tick")
## This body's own RID, for [member _ray]'s exclude list.
var _self_rids: Array[RID] = []
## Counters (smoke, probes): ticks moved, props shoved, blocks handled,
## re-plans asked, lane escapes asked.
var moves := 0
var pushes := 0
var blocks := 0
var replans := 0
var lane_escapes := 0
## The prop last shoved ([method _push]) and when, and one that would not
## move: a wall until [member _stubborn_until] (msec).
var _push_frame := -1000
var _push_id := 0
var _stubborn_id := 0
var _stubborn_until := 0
## The last steering ray looked through a loose prop, where it hit it, and
## the side this body is stepping round props on (kept until the msec stamp).
var _saw_loose := false
var _loose_at := Vector3.ZERO
var _loose_r := 0.4
var _loose_id := 0
## The prop being walked round ([method _round_prop]).
var _round_id := 0
var _prop_side := 1.0
var _prop_side_until := 0
var _prop_shove_until := 0
## Block watchdog state ([method _watch_block]).
var blocked := 0.0
var _blk_at := Vector3.INF
var _blk_time := 0.0
var _blk_frame := -1000
var _blk_want := 0.0
var _blk_good := 0
var _blk_tries := 0
var _blk_rest_until := 0
## Last physics frame the slide met something upright (a wall, a prop).
var _wall_frame := -1000
## Where the walk is heading this tick (the last [method steer] point).
var _aim := Vector3.INF
## The way round being walked after a block ([method _walk_escape]).
var _escape := PackedVector3Array()
var _escape_i := 0
var _escape_left := 0.0
## Lanes: last frame [method follow_route] ran, the look-ahead timer and its
## misses, the navmesh walk asked for a blocked lane and where it rejoins.
var _lane_frame := -1000
var _lane_probe := 0.0
var _lane_looks := 0
var _lane_tries := 0
var _lane_job: NpcNav.PathJob = null
var _lane_rejoin := 0.0
var _lane_wait := false
var _lane_snap_in := 0
## [method path_is_closed] for the lane with this instance id (asked every
## tick; the answer never changes).
var _closed_id := 0
var _closed := false
## Main-thread time in the obstacle look-aheads ([method _detour_needed],
## [method _look_down_route]) and how many ran past their cheap gates
## (probe counters; usec).
static var obstacle_check_usec := 0
static var obstacle_checks := 0
var route: Path3D
var route_offset: float = 0.0
var route_dir: float = 1.0
var route_loop: bool = true
var route_ping: bool = false
var route_stuck: float = 0.0
var route_side: float = 0.0
var _route_side_to: float = 0.0
var route_width: float = 2.6
var _route_side_timer: float = 0.0
var _form_stuck: float = 0.0
var plan: PackedVector3Array = PackedVector3Array()
var plan_i: int = 0
var plan_goal := Vector3.ZERO
var _plan_refresh: float = 0.0
## The current plan came off the navmesh (door crossings in it are real).
var plan_on_mesh := false
## ...and stops short of the goal: there is no walkable way all the way.
var plan_partial := false
## A replan running on a worker thread ([method follow_plan]); its
## [member NpcNav.PathJob.to] is the goal it was asked for.
var _plan_job: NpcNav.PathJob = null
## Which way along a wall the last head-on contact slid (see _slide_off_wall).
var _slide_side: float = 1.0
## Physics frame of the last [method hunt]: while recent, steering
## leans off other hunters ([ChaseSpread]).
var _spread_frame: int = -1000
var _stall_at := Vector3.INF
var _stall_best: float = INF
var stall_time: float = 0.0
var _route_check_at := Vector3.ZERO
var _route_check_time: float = 0.0
var _breach_door: Node = null
var _breach_scan: float = 0.0
var _breach_stuck: float = 0.0
var _breach_gap: float = -1.0
var _breach_cool: float = 0.0
## Key holders: the door last opened on the way, to shut behind.
var door_behind: Node
var _door_side := 0.0
var _door_age := 0.0
var door_swing := 0.0
var _goal_best := INF
var _goal_still := 0.0
## A detour round [NavObstacles] boxes on the plan, solving on a worker
## thread, and the plan points it hands back to once round
## ([method _detour_needed]).
var detour_job: NavDetour = null
var _detour_rest := PackedVector3Array()
var _detour_check := 0.0
var _detour_ver := -1
var _detour_leg := -1
## Goal no detour reached, and how long it is left alone. Failed while the
## navmesh was about to change ([member _detour_stale]): only a wait, not a
## blocked goal.
var _detour_failed := Vector3.INF
var _detour_fail_left := 0.0
var _detour_stale := false
var _detour_streak := 0
var _detour_streak_at := 0.0
## A detour that ends short of a covered goal (nudged off a box): arriving
## there counts as arriving at [member _detour_nudged_for].
var _detour_nudged_for := Vector3.INF
var _detour_nudged_at := Vector3.INF
## Sidewalk walkers: the detour off the lane and back ([method _look_down_route]).
var _route_detour_job: NavDetour = null
var route_detour := PackedVector3Array()
var _route_detour_i := 0
var _route_detour_left := 0.0
var _route_rejoin := 0.0
var _route_look := 0.0
var _route_look_ver := -1
var _route_detour_cool := 0.0
## Where the current flight is running to and from ([method flee_from]).
var flee_dest := Vector3.ZERO
var flee_origin := Vector3.ZERO


## Runs from [param origin] at [param speed]: keeps the current escape leg
## ([member flee_dest]) and asks the body for the next one
## ([method Npc._retarget_flee], so a subclass can pick its own bolt-hole)
## when it is reached or the run stalls. True on the tick a new leg starts.
func flee_from(origin: Vector3, delta: float, speed: float) -> bool:
	var fresh := false
	flee_origin = origin
	var dest := flee_dest
	dest.y = npc.global_position.y
	if flee_dest == Vector3.ZERO or npc.global_position.distance_to(dest) < 1.4 or stalled():
		reset_stall()
		npc._retarget_flee()
		dest = flee_dest
		dest.y = npc.global_position.y
		fresh = true
	chase(dest, delta, speed)
	return fresh


## Brake and stand ([method Npc.ped_stand] also settles the idle / talk state).
func stop(delta: float) -> void:
	npc.ped_stand(delta)


## The body's one move of the tick: step up kerbs and stairs, slide, then
## read what it ran into (lane bumps, the stall watchdog). Every NPC script
## moves through here, never through move_and_slide of its own.
func move(delta: float) -> void:
	moves += 1
	# Every walking body runs this each tick: the body's fields are read once.
	var want := npc.velocity
	var want2 := want.x * want.x + want.z * want.z
	var walking := want2 > 0.04
	var frame := Engine.get_physics_frames()
	if _escape_left > 0.0:
		# The AI stopped on purpose: the way round is dropped with the walk.
		if not walking or not _walk_escape(delta, sqrt(want2)):
			_escape_left = 0.0
		else:
			want = npc.velocity
	if not step_on_contact and frame - _push_frame > 2:
		StepMover.try_step(npc, delta, npc.max_step_height)
	npc.move_and_slide()
	if not walking:
		route_stuck = 0.0
		blocked = 0.0
		return
	var on_wall := npc.is_on_wall()
	var pushing := false
	if on_wall:
		_wall_frame = frame
		pushing = _touch(want.x, want.z, sqrt(want2))
		# A kerb or a stair riser (not a bag or a box it is shoving): up onto
		# it and on, in this same tick.
		if step_on_contact and frame - _push_frame > 2 and _step_up(want, delta):
			on_wall = npc.is_on_wall()
	var state := npc._state
	var near := npc._lod == 0
	# Walked into something: off the lane and round it, or turn around,
	# instead of charging the wall.
	var bumped := false
	if state == 1 and on_wall and not pushing:
		var got := npc.velocity
		bumped = got.x * got.x + got.z * got.z < 0.0625
	if bumped:
		if route == null:
			# Head-on block: the stall watchdog gives up twice as fast.
			stall_time += delta
		elif not on_route_detour():
			route_stuck += 1.0
			if route_stuck >= 2.0:
				route_stuck = 0.0
				if frame - _lane_frame > 1 or not _lane_blocked(true):
					_lane_turn_back()
	else:
		route_stuck = 0.0
	if near:
		if route != null and state == 1 and not on_route_detour():
			if on_wall:
				_keep_route_off_walls(delta)
			if not pushing:
				_watch_route_progress(delta)
		_watch_block(sqrt(want2), delta, frame)


## The slide met something upright: when it is a step ([StepMover] lifts the
## body onto kerbs, lips and stair risers up to the body's max step), the
## rest of this tick's move is made from on top of it. The step test (a ray
## and two shape casts) used to run before every walking tick's slide; a
## body only needs it on the tick it bumps into something
## ([member step_on_contact] false is the old order).
func _step_up(want: Vector3, delta: float) -> bool:
	var got := npc.velocity
	var at := npc.global_position
	npc.velocity = Vector3(want.x, got.y, want.z)
	StepMover.try_step(npc, delta, npc.max_step_height)
	var up := npc.global_position.y - at.y
	if up < StepMover.MIN_CLIMB:
		# Once more from a hand's width back, where the old order first made
		# the test: on a steep flight the next riser is out of its wall ray's
		# reach from there. Its bump probe is as long as the walk in a tick
		# (never under 0.12 m), so the speed is set to reach the riser again.
		var flat := Vector3(want.x, 0.0, want.z)
		var speed := flat.length()
		var probe := maxf(speed, (STEP_BACK + 0.12) / maxf(delta, 0.001))
		npc.global_position = at - flat * (STEP_BACK / speed)
		npc.velocity = Vector3(flat.x * probe / speed, got.y, flat.z * probe / speed)
		StepMover.try_step(npc, delta, npc.max_step_height)
		up = npc.global_position.y - at.y
		if up < StepMover.MIN_CLIMB:
			npc.global_position = at
			npc.velocity = got
			return false
		npc.global_position = Vector3(at.x, at.y + up, at.z)
		npc.velocity = Vector3(want.x, got.y, want.z)
	npc.move_and_slide()
	return true


## The slide met something upright while walking [param speed] m/s along
## (x, z): loose props in the way are shoved ([method _push]). True when a
## prop was all that was hit (not a block: the walk carries on).
func _touch(want_x: float, want_z: float, speed: float) -> bool:
	var dir := Vector3(want_x / speed, 0.0, want_z / speed)
	var shoved := false
	var walled := false
	for i in npc.get_slide_collision_count():
		var col := npc.get_slide_collision(i)
		var normal := col.get_normal()
		if normal.y > 0.6:
			continue
		var body := col.get_collider()
		if _looks_through(body):
			_push(body as RigidBody3D, dir, speed)
			shoved = true
		elif normal.x * dir.x + normal.z * dir.z < -0.5:
			walled = true
	return shoved and not walled


## Straight onto [param point] over the last metre (no plan, no wall rays),
## never past it: the exact stop on a post or a mark.
func glide_to(point: Vector3, delta: float, speed: float) -> void:
	var to := Vector3(point.x - npc.global_position.x, 0.0, point.z - npc.global_position.z)
	var gap := to.length()
	if gap < 0.0001:
		return
	var pace := minf(speed, gap / maxf(delta, 0.001))
	npc.velocity = Vector3(to.x / gap * pace, npc.velocity.y, to.z / gap * pace)
	npc.ped_face(point, delta)
	npc._state = 1


## Slow down in place (a body that stops to shoot, wait or look).
func brake(delta: float, rate: float = 14.0) -> void:
	var vel := npc.velocity
	vel.x = move_toward(vel.x, 0.0, rate * delta)
	vel.z = move_toward(vel.z, 0.0, rate * delta)
	npc.velocity = vel


## Binds the authored sidewalk lane ([NpcPath]) this body walks with
## [method follow_route], starting [param offset] m along it. Null unbinds.
func bind_route(lane: Node, offset: float, loop_path: bool = true, ping: bool = false) -> void:
	route = lane as Path3D
	route_offset = offset
	route_loop = loop_path
	route_ping = ping
	route_width = 2.6
	if lane != null:
		route_width = maxf(float(lane.get("path_width")), 0.4)
	pick_route_side(true)


func snap_to_route() -> void:
	if route == null or route.curve == null:
		return
	var at := route_sample(route as Path3D, route_offset)
	npc.global_position = at
	npc.net_position = at
	npc.reset_physics_interpolation()


func follow_route(delta: float) -> void:
	var path := route as Path3D
	if path == null or path.curve == null:
		return
	var span := path.curve.get_baked_length()
	if span < 0.2:
		return
	_lane_frame = Engine.get_physics_frames()
	if _follow_route_detour(delta):
		return
	_look_down_route(path, span, delta)
	_probe_lane(path, span, delta)
	_tick_route_side(delta)
	# Stay on the nearest point of *this* stretch of spline. Ignore a closer
	# sample on the far side of a building (same curve, opposite sidewalk).
	# The nearest-point search walks every baked point of the lane (thousands
	# on a long one): every LANE_SNAP_TICKS-th full-rate tick, and the offset
	# rides on the body's own speed in between. Far bodies think rarely
	# anyway and look every time.
	var here := npc.global_position
	var vel := npc.velocity
	_lane_snap_in -= 1
	if _lane_snap_in <= 0 or npc._lod != 0:
		_lane_snap_in = LANE_SNAP_TICKS
		var closest := clampf(path.curve.get_closest_offset(path.to_local(here)), 0.0, span)
		var closest_pos := route_sample(path, closest)
		var to_closest := closest_pos - here
		to_closest.y = 0.0
		var snap := 2.0 + absf(route_side)
		if to_closest.length() < snap and absf(closest - route_offset) <= 3.5:
			route_offset = lerpf(route_offset, closest, 0.5)
		elif to_closest.length() < 0.55:
			route_offset = closest
	else:
		route_offset += route_dir * delta * sqrt(vel.x * vel.x + vel.z * vel.z)
	var look := _next_path_offset(path, span, 1.1)
	var target := route_sample(path, look)
	npc._target = target
	npc._state = 1
	var to_target := target - here
	to_target.y = 0.0
	if to_target.length_squared() < 0.04:
		vel.x = move_toward(vel.x, 0.0, 6.0 * delta)
		vel.z = move_toward(vel.z, 0.0, 6.0 * delta)
		npc.velocity = vel
		return
	var dir := to_target.normalized()
	var pace := npc.walk_speed
	vel.x = dir.x * pace
	vel.z = dir.z * pace
	npc.velocity = vel
	npc.set_world_yaw(lerp_angle(npc.world_yaw(), atan2(-dir.x, -dir.z),
		1.0 - exp(-8.0 * delta)))


## On a detour off the lane: walk its corners, then pick the lane up again at
## [member _route_rejoin]. True while it steers.
func _follow_route_detour(delta: float) -> bool:
	if _route_detour_cool > 0.0:
		_route_detour_cool -= delta
	if _route_detour_job != null and _route_detour_job.is_done():
		var job := _route_detour_job
		_route_detour_job = null
		if job.status == NavDetour.OK and job.from.distance_to(npc.global_position) < 1.5:
			route_detour = job.path
			_route_detour_i = 0
			_route_detour_left = NpcNav.path_length(job.path, npc.global_position) / maxf(npc.walk_speed, 0.5) + 4.0
		elif job.status != NavDetour.OK:
			# No way round on this side: back the way we came.
			route_dir *= -1.0
			pick_route_side(false)
			_route_detour_cool = 3.0
	if _lane_job != null:
		# The navmesh walk round a blocked stretch ([method _lane_blocked]).
		if _lane_job.is_done():
			var asked := _lane_job
			_lane_job = null
			if asked.from.distance_to(npc.global_position) < 1.5:
				_take_lane_path(asked.to, asked.path)
		elif _lane_wait:
			# Against it: stand rather than push on while the answer comes.
			brake(delta, 10.0)
			return true
	if route_detour.is_empty():
		return false
	_route_detour_left -= delta
	while _route_detour_i < route_detour.size() and _route_detour_left > 0.0:
		var wp := route_detour[_route_detour_i]
		if Vector2(wp.x - npc.global_position.x, wp.z - npc.global_position.z).length() <= 0.35:
			_route_detour_i += 1
			continue
		wp.y = npc.global_position.y
		steer(wp, delta, npc.walk_speed, 0.0)
		return true
	if _route_detour_left <= 0.0:
		# Pushed off it (a crowd, a car pulling in): try the lane again.
		_route_detour_cool = 1.0
	else:
		route_offset = _route_rejoin
	route_detour = PackedVector3Array()
	return false


## A detour job is running or being walked: the bump and stall checks of
## the lane stay out of it.
func on_route_detour() -> bool:
	return _route_detour_job != null or not route_detour.is_empty() or (_lane_job != null and _lane_wait)


## Looks [constant ROUTE_LOOK] m down the lane for a standing car or a piece
## of furniture across it ([NavObstacles]). One found: a detour from here to
## the lane past it starts solving; the walk carries on meanwhile.
func _look_down_route(path: Path3D, span: float, delta: float) -> void:
	# The timer first: most ticks end here.
	_route_look -= delta
	if _route_look_ver != NavObstacles.version:
		_route_look_ver = NavObstacles.version
		_route_look = minf(_route_look, DETOUR_SOON)
	if _route_look > 0.0:
		return
	if _route_detour_job != null or _route_detour_cool > 0.0 or not NpcNav.is_ready():
		_route_look = 0.0
		return
	_route_look = ROUTE_LOOK_EVERY
	if not NavObstacles.any_near(npc.global_position, ROUTE_LOOK + 2.0):
		return
	var t0 := Time.get_ticks_usec()
	_ask_route_detour(path, span)
	obstacle_check_usec += Time.get_ticks_usec() - t0
	obstacle_checks += 1


## [method _look_down_route] past its gates.
func _ask_route_detour(path: Path3D, span: float) -> void:
	var step := ROUTE_LOOK / 4.0
	var ahead := PackedVector3Array()
	for i in range(1, 5):
		var off := _route_ahead(path, span, step * float(i))
		if off < 0.0:
			break
		ahead.append(route_sample(path, off))
	var hit := NavObstacles.path_hit(npc.global_position, ahead, 0, ROUTE_LOOK + 1.0)
	if hit < 0:
		return
	# Past it: the first lane spot after the box that is clear of every pad,
	# plus a little.
	var walked := step * float(hit)
	var entered := false
	var rejoin := -1.0
	while walked <= DETOUR_REJOIN_MAX:
		var off := _route_ahead(path, span, walked)
		if off < 0.0:
			break
		var blocked := NavObstacles.point_blocked(route_sample(path, off))
		if blocked:
			entered = true
		elif entered or walked >= step * float(hit + 1):
			rejoin = _route_ahead(path, span, walked + 0.6)
			break
		walked += 0.4
	if rejoin < 0.0:
		# Blocked to the lane's end: the old bump-and-turn handles it.
		return
	_route_rejoin = rejoin
	_route_detour_job = NpcNav.request_detour(npc.global_position, route_sample(path, rejoin))
	if _route_detour_job == null:
		_route_look = 0.0


## Offset [param ahead] m on along the travel direction, wrapping only on a
## closed loop; -1 past an open end (nothing flips, unlike
## [method _next_path_offset]).
func _route_ahead(path: Path3D, span: float, ahead: float) -> float:
	var raw := route_offset + ahead * route_dir
	if raw >= 0.0 and raw <= span:
		return raw
	if route_loop and path_is_closed(path, span):
		return fposmod(raw, span)
	return -1.0


## Next sample along the current travel direction. Only wraps when the
## spline actually closes on itself; otherwise we reverse at the ends.
func _next_path_offset(path: Path3D, span: float, ahead: float) -> float:
	var raw := route_offset + ahead * route_dir
	if raw >= 0.0 and raw <= span:
		return raw
	if route_loop and path_is_closed(path, span):
		return fposmod(raw, span)
	route_dir *= -1.0
	return clampf(route_offset + ahead * route_dir, 0.0, span)


func route_sample(path: Path3D, offset: float) -> Vector3:
	if path.curve == null:
		return path.global_position
	var span := path.curve.get_baked_length()
	var t := clampf(offset, 0.0, span)
	if route_loop and span > 0.05:
		t = fposmod(offset, span)
	var along := path.to_global(path.curve.sample_baked(t))
	if absf(route_side) < 0.04:
		return along
	var look := clampf(t + 0.85 * route_dir, 0.0, span)
	var ahead := path.to_global(path.curve.sample_baked(look))
	var tangent := ahead - along
	tangent.y = 0.0
	if tangent.length_squared() < 0.01:
		return along
	return along + tangent.normalized().cross(Vector3.UP) * route_side


func pick_route_side(initial: bool = false) -> void:
	var half := route_width * 0.5
	var rng := RandomNumberGenerator.new()
	if initial:
		rng.seed = hash(npc.name) + 17
	else:
		rng.randomize()
	var side := rng.randf_range(-half, half)
	if absf(side) < 0.28:
		side = 0.28 * (1.0 if rng.randf() > 0.5 else -1.0)
	_route_side_to = clampf(side, -half, half)
	if initial:
		route_side = _route_side_to
	_route_side_timer = rng.randf_range(3.5, 8.0)


func _tick_route_side(delta: float) -> void:
	route_side = move_toward(route_side, _route_side_to, 0.35 * delta)
	_route_side_timer -= delta
	if _route_side_timer <= 0.0:
		pick_route_side(false)


## The lane offset can push a walker into a shopfront where the sidewalk
## narrows. On a side contact, slide the offset away from that wall.
func _keep_route_off_walls(delta: float) -> void:
	for i in npc.get_slide_collision_count():
		var col := npc.get_slide_collision(i)
		var normal := col.get_normal()
		if normal.y > 0.5:
			continue
		# Same lateral axis as route_sample: heading x up.
		var heading := Vector3(-sin(npc.world_yaw()), 0.0, -cos(npc.world_yaw()))
		var side := normal.dot(heading.cross(Vector3.UP))
		if absf(side) < 0.3:
			continue
		var half := route_width * 0.5
		_route_side_to = clampf(route_side + signf(side) * 0.6, -half, half)
		route_side = move_toward(route_side, _route_side_to, 1.5 * delta)
		_route_side_timer = maxf(_route_side_timer, 2.0)
		return


## Grinding along a wall keeps enough speed to dodge the bump check above.
## Under half a metre of travel in two seconds of walking turns them around.
func _watch_route_progress(delta: float) -> void:
	_route_check_time += delta
	if _route_check_time < 2.0:
		return
	if _route_check_at.distance_to(npc.global_position) < 0.5:
		route_dir *= -1.0
		pick_route_side(false)
	_route_check_at = npc.global_position
	_route_check_time = 0.0


func path_is_closed(path: Path3D, span: float) -> bool:
	var id := path.get_instance_id()
	if id == _closed_id:
		return _closed
	_closed_id = id
	_closed = _measure_closed(path, span)
	return _closed


func _measure_closed(path: Path3D, span: float) -> bool:
	var a := path.to_global(path.curve.sample_baked(0.0))
	var b := path.to_global(path.curve.sample_baked(span))
	a.y = 0.0
	b.y = 0.0
	return a.distance_to(b) < 1.6


func go_to(point: Vector3, delta: float, speed: float = -1.0) -> bool:
	var pace := npc.walk_speed if speed <= 0.0 else speed
	var to_target := point - npc.global_position
	to_target.y = 0.0
	var pathed := NpcNav.is_ready()
	if to_target.length() < (0.6 if pathed else 0.4) or _at_nudged_goal(point):
		if npc._is_talk_event():
			npc.ped_begin_talk()
			npc.ped_stand(delta)
		else:
			npc.ped_stand(delta)
		return true
	if pathed:
		# Hangout wanderers and event walkers used to beeline through walls.
		follow_plan(point, delta, pace)
		npc._state = 1
		return false
	var dir := to_target.normalized()
	npc.velocity = Vector3(dir.x * pace, npc.velocity.y, dir.z * pace)
	npc.set_world_yaw(lerp_angle(npc.world_yaw(), atan2(-dir.x, -dir.z),
		1.0 - exp(-8.0 * delta)))
	npc._state = 1
	return false


## [param point] was covered by a box and the detour stopped beside it: the
## body is there.
func _at_nudged_goal(point: Vector3) -> bool:
	if _detour_nudged_for == Vector3.INF or _detour_nudged_for.distance_to(point) > 0.3:
		return false
	return Vector2(_detour_nudged_at.x - npc.global_position.x,
		_detour_nudged_at.z - npc.global_position.z).length() < 0.45


## No walk reaches [param goal] for now: it is walled in by furniture or
## cars, or inside one ([NavDetour] found no way). Callers pick another goal
## or give up instead of pushing into it. Clears itself after
## [constant DETOUR_RETRY] s (the layout may have changed).
func goal_blocked(goal: Vector3) -> bool:
	if _detour_waiting(goal) and not _detour_stale:
		return true
	# The mesh itself (furniture baked in) has no way all the way there.
	return plan_on_mesh and plan_partial and plan_goal.distance_to(goal) < 0.5 \
		and not NpcNav.rebake_pending()


## No detour reached [param goal] a moment ago: stand and wait out
## [constant DETOUR_RETRY] before asking again.
func _detour_waiting(goal: Vector3) -> bool:
	return _detour_fail_left > 0.0 and _detour_failed.distance_to(goal) < 0.5


func keep_formation(delta: float, leader: Node, offset: Vector3) -> void:
	var lead := leader as Npc
	if lead == null or not is_instance_valid(lead):
		npc.ped_tick_route(delta)
		return
	if lead.nav.route == route and route != null:
		var lag := 0.7 + absf(offset.z)
		route_offset = lead.nav.route_offset - lag * lead.nav.route_dir
		route_dir = lead.nav.route_dir
		route_side = offset.x
	var dest := _formation_point(lead, offset)
	var gap := dest.distance_to(Vector3(npc.global_position.x, dest.y, npc.global_position.z))
	var pace := npc.walk_speed
	if gap > 2.4:
		pace = npc.walk_speed * 1.2
	if gap > 6.0:
		pace = npc.walk_speed * 1.35
	if _form_stuck > 0.55:
		dest = _path_rejoin_point(lead)
		pace = npc.walk_speed * 1.3
	if steer(dest, delta, pace):
		_form_stuck = 0.0
		return
	if npc.get_slide_collision_count() > 0 and npc.velocity.length() < 0.35:
		_form_stuck += delta
	else:
		_form_stuck = maxf(_form_stuck - delta * 1.4, 0.0)


func _formation_point(lead: Npc, offset: Vector3) -> Vector3:
	if route != null and is_instance_valid(route) and lead.nav.route == route:
		return route_sample(route as Path3D, route_offset)
	var dest: Vector3 = lead.global_position + lead.global_transform.basis * offset
	dest.y = npc.global_position.y
	return dest


func _path_rejoin_point(lead: Npc) -> Vector3:
	if route == null or not is_instance_valid(route):
		return lead.global_position
	var path := route as Path3D
	if path == null or path.curve == null:
		return lead.global_position
	var along := path.curve.get_closest_offset(path.to_local(npc.global_position))
	var saved := route_side
	route_side = 0.0
	var at := route_sample(path, along)
	route_side = saved
	return at


## [param arrive] is the stop distance; path corners pass 0 so the walker
## does not halt on each one.
func steer(point: Vector3, delta: float, speed: float = -1.0,
		arrive: float = 0.45) -> bool:
	var pace := npc.walk_speed if speed <= 0.0 else speed
	var to_target := point - npc.global_position
	to_target.y = 0.0
	if to_target.length() < maxf(arrive, 0.01):
		npc.ped_stand(delta)
		return true
	_aim = point
	var desired := to_target.normalized()
	if Engine.get_physics_frames() - _spread_frame <= ChaseSpread.KEEP_FRAMES:
		desired = ChaseSpread.separate(npc, desired)
		if desired == Vector3.ZERO:
			# Hemmed in by other hunters: wait a beat rather than walk into one.
			npc.velocity = Vector3(0.0, npc.velocity.y, 0.0)
			npc._state = 0
			return false
	# Navmesh corners and wander spots sit half a metre off walls; a probe
	# longer than the gap sees the wall behind the point and swerves off it.
	var dir := _avoid_walls(desired, minf(1.15, to_target.length() + 0.35))
	dir = _slide_off_wall(dir, to_target)
	npc.velocity = Vector3(dir.x * pace, npc.velocity.y, dir.z * pace)
	npc.set_world_yaw(lerp_angle(npc.world_yaw(), atan2(-dir.x, -dir.z),
		1.0 - exp(-8.0 * delta)))
	npc._state = 1
	return false


## The body stops dead on a wall met within ~15 degrees of head-on instead of
## sliding. The steering rays run down the body's centre line, so a corner
## caught on the shoulder never shows up in them: turn along the wall instead.
## Uses last step's contacts, so it costs nothing while walking free.
func _slide_off_wall(dir: Vector3, to_target: Vector3) -> Vector3:
	# Floor contacts only (every walking tick): nothing to read.
	if not npc.is_on_wall():
		return dir
	for i in npc.get_slide_collision_count():
		var col := npc.get_slide_collision(i)
		var normal := col.get_normal()
		# A loose prop is shoved, not slid along.
		if absf(normal.y) > 0.5 or _looks_through(col.get_collider()):
			continue
		normal.y = 0.0
		normal = normal.normalized()
		if dir.dot(normal) > -0.7:
			continue
		var along := Vector3.UP.cross(normal)
		var side := along.dot(to_target)
		# Dead on: keep the side picked last time instead of flickering.
		if absf(side) > 0.05 * to_target.length():
			_slide_side = signf(side)
		return (along * _slide_side + normal * 0.25).normalized()
	return dir


## Two rays at shoulder width, chest high, following the slope to [param to].
## A clear centre line still lets the shoulder catch a wall corner.
func _leg_clear(to: Vector3) -> bool:
	var from := npc.global_position
	var leg := to - from
	leg.y = 0.0
	if leg.length_squared() < 0.01:
		return true
	var lateral := leg.normalized().cross(Vector3.UP) * SHOULDER
	return _cast(from + CHEST + lateral, to + CHEST + lateral, WALL_MASK).is_empty() \
		and _cast(from + CHEST - lateral, to + CHEST - lateral, WALL_MASK).is_empty()


func _avoid_walls(desired: Vector3, reach: float = 1.15) -> Vector3:
	_saw_loose = false
	if probe_clear(desired, reach):
		# No wall. A loose prop on the line (the ray looked through it): step
		# round it when a side is open, else walk on and shove it.
		if _saw_loose:
			return _round_prop(desired, reach)
		# Just stepped round one: the centre line clears it before the
		# shoulders do. Two more rays, only for this moment.
		if _prop_side_until != 0:
			if Time.get_ticks_msec() >= _prop_side_until:
				_prop_side_until = 0
			else:
				var from := npc.global_position + CHEST
				var lateral := desired.cross(Vector3.UP) * PROP_SHOULDER
				var ahead := desired * reach
				_cast(from + lateral, from + lateral + ahead, 16)
				_cast(from - lateral, from - lateral + ahead, 16)
				if _saw_loose:
					return _round_prop(desired, reach)
		return desired
	var best := desired
	var best_score := -999.0
	for angle_deg: float in WALL_HINTS:
		var hint := desired.rotated(Vector3.UP, deg_to_rad(angle_deg))
		if not probe_clear(hint, reach - 0.1):
			continue
		var score := hint.dot(desired)
		if score > best_score:
			best_score = score
			best = hint
	if best_score > -2.0:
		return best.normalized()
	return desired


## A loose prop is on the line [param desired] and no wall is: walk round
## it when there is room. Looked at once per prop ([method _flank_open]): the
## side the walk already leans to, then the other. The body then circles the
## prop [constant PROP_KEEP] m clear of its side until the line to the goal
## is clear, keeping that side (no dithering in front of it). No room on
## either side, or the way round shuts: [param desired] itself for
## [constant PROP_SHOVE_MSEC], and the body shoves the prop aside as it
## walks into it ([method _push]).
func _round_prop(desired: Vector3, reach: float) -> Vector3:
	var now := Time.get_ticks_msec()
	if now < _prop_shove_until:
		return desired
	var here := npc.global_position
	var to_prop := Vector3(_loose_at.x - here.x, 0.0, _loose_at.z - here.z)
	var dist := to_prop.length()
	if dist < 0.05:
		return desired
	var toward := to_prop / dist
	var right := toward.cross(Vector3.UP)
	var keep := _loose_r + PROP_KEEP
	var side := _prop_side
	# A prop it is not already walking round: which side, if any.
	if now >= _prop_side_until or _loose_id != _round_id:
		_round_id = _loose_id
		side = 1.0 if desired.x * right.x + desired.z * right.z >= 0.0 else -1.0
		if not _flank_open(here, toward, right * (side * keep), dist):
			side = -side
			if not _flank_open(here, toward, right * (side * keep), dist):
				_prop_shove_until = now + PROP_SHOVE_MSEC
				return desired
	# Onto the circle from outside it, back out from inside it.
	var pull := clampf((dist - keep) * 2.0, -1.0, 1.0)
	var way := (right * side + toward * pull).normalized()
	_saw_loose = false
	if not probe_clear(way, minf(reach, 0.9)) or _saw_loose:
		_prop_shove_until = now + PROP_SHOVE_MSEC
		_prop_side_until = 0
		return desired
	_prop_side = side
	_prop_side_until = now + 1200
	return way


## Room to pass the prop [param dist] m along [param toward] on the side
## [param out] points to (its length is the gap kept from the prop's axis):
## the lines from the body to the spot beside the prop and on past it are
## clear of walls, furniture, cars and other props.
func _flank_open(here: Vector3, toward: Vector3, out: Vector3, dist: float) -> bool:
	var at := _loose_at
	var radius := _loose_r
	var id := _loose_id
	var flank := here + toward * dist + out + CHEST
	_saw_loose = false
	var open := _cast(here + CHEST, flank, WALL_MASK).is_empty() and not _saw_loose
	if open:
		open = _cast(flank, flank + toward * 0.9, WALL_MASK).is_empty() and not _saw_loose
	# The rays may have looked through (and noted) another prop.
	_loose_at = at
	_loose_r = radius
	_loose_id = id
	return open


## Picks [member flee_dest]: a spot that really gets away from [param origin]
## (a sidewalk lane point, else the first escape bearing whose navmesh route
## ends farther off, else a short hop along open ground).
func pick_flee(origin: Vector3) -> void:
	var from := origin
	from.y = npc.global_position.y
	var away := npc.global_position - from
	away.y = 0.0
	if away.length_squared() < 0.04:
		away = -npc.global_basis.z
	away = away.normalized()
	var via := _flee_sidewalk_point(from)
	if via != Vector3.ZERO:
		flee_dest = via
		return
	var run := randf_range(12.0, 18.0)
	if NpcNav.is_ready():
		# First escape bearing whose route really gets away, so nobody sprints
		# face-first into a shopfront. Rays are ~300x cheaper than a path
		# query, so bearings straight into a wall are skipped before asking.
		var here := npc.global_position.distance_to(from)
		var step := away
		var asked := 0
		for spin: float in [0.0, 35.0, -35.0, 70.0, -70.0, 110.0, -110.0]:
			var bearing := away.rotated(Vector3.UP, deg_to_rad(spin))
			if not probe_clear(bearing, 3.5):
				continue
			if asked == 0:
				step = bearing
			# A whole crowd panics on the same gunshot: the rest of this
			# search waits for a later frame (see the short step below).
			if asked >= 3 or not take_budget(1):
				break
			asked += 1
			var path := NpcNav.path_toward(npc.global_position, npc.global_position + bearing * run)
			if path.is_empty():
				continue
			var end := path[path.size() - 1]
			if end.distance_to(from) <= here + 3.0:
				continue
			flee_dest = end
			adopt(path, end)
			return
		# Short hop along open ground; the real escape is picked on arrival.
		flee_dest = npc.global_position + step * randf_range(2.5, 3.5)
		flee_dest.y = npc.global_position.y
		return
	flee_dest = npc.global_position + away * run
	flee_dest.y = npc.global_position.y


func _flee_sidewalk_point(from: Vector3) -> Vector3:
	if not npc.is_inside_tree():
		return Vector3.ZERO
	var here := npc.global_position.distance_to(from)
	var best := Vector3.ZERO
	var best_gain := 2.0
	for node: Node in npc.get_tree().get_nodes_in_group(&"npc_path"):
		var path := node as Path3D
		if path == null or path.curve == null:
			continue
		var span := path.curve.get_baked_length()
		if span < 1.0:
			continue
		var off_me := path.curve.get_closest_offset(path.to_local(npc.global_position))
		var on_me := path.to_global(path.curve.sample_baked(off_me))
		if npc.global_position.distance_to(on_me) > 20.0:
			continue
		for dir: float in [1.0, -1.0]:
			for i in range(2, 9):
				var raw := off_me + dir * float(i) * 3.4
				if path_is_closed(path, span):
					raw = fposmod(raw, span)
				else:
					raw = clampf(raw, 0.0, span)
				var at := path.to_global(path.curve.sample_baked(raw))
				at.y = npc.global_position.y
				var gain := at.distance_to(from) - here
				if gain <= best_gain:
					continue
				best_gain = gain
				best = at
	return best


func clear() -> void:
	_plan_job = null
	detour_job = null
	_detour_rest = PackedVector3Array()
	_detour_leg = -1
	_detour_nudged_for = Vector3.INF
	plan = PackedVector3Array()
	plan_i = 0
	plan_goal = Vector3.ZERO
	_plan_refresh = 0.0
	plan_on_mesh = false
	plan_partial = false
	_escape_left = 0.0
	_aim = Vector3.INF
	_blk_tries = 0
	reset_stall()


## Take a corner path that was already queried (wander pick, flee pick) as the
## current plan, so [method follow_plan] does not ask for it again.
func adopt(path: PackedVector3Array, goal: Vector3) -> void:
	_plan_job = null
	plan = _drop_start(path) if path.size() >= 2 else path
	plan_i = 0
	plan_goal = goal
	_plan_refresh = 0.4
	plan_on_mesh = true
	plan_partial = false
	reset_stall()
	_detour_leg = -1


## 0 = chase as usual. 1 = walking up to a shut door. 2 = standing through the
## three ticks (and until the panel is open enough to walk).
func breach_door(delta: float, speed: float) -> int:
	if not npc.can_breach_doors():
		_breach_door = null
		return 0
	if _breach_cool > 0.0:
		_breach_cool -= delta
		return 0
	var focus := npc.breach_focus()
	if focus == Vector3.INF:
		_breach_door = null
		return 0
	if _breach_door != null and not _door_still_ahead(_breach_door, focus):
		_breach_door = null
	if _breach_door == null:
		_breach_scan -= delta
		if _breach_scan > 0.0:
			return 0
		_breach_scan = 0.25
		_breach_door = _door_ahead(focus)
		if _breach_door == null:
			return 0
		_breach_gap = -1.0
		_breach_stuck = 0.0
	var approach: Vector3 = _breach_door.call("approach_point", npc.global_position)
	var gap_v := approach - npc.global_position
	gap_v.y = 0.0
	var gap := gap_v.length()
	if gap > DOOR_STAND_RANGE:
		follow_plan(approach, delta, speed)
		# Headway against the closest we have been, not the last frame: a
		# frame of walking is far less than the 0.12 m step.
		if _breach_gap < 0.0 or gap < _breach_gap - 0.12:
			_breach_gap = gap
			_breach_stuck = 0.0
		else:
			_breach_stuck += delta
			if _breach_stuck > 2.8:
				_breach_stuck = 0.0
				_breach_gap = -1.0
				_breach_door = null
				_breach_cool = 4.0
				return 0
		return 1
	_breach_stuck = 0.0
	_breach_gap = gap
	_breach_door.call("request_breach", npc.global_position)
	var face_at: Vector3 = _breach_door.call("passage_center")
	npc.ped_face(face_at, delta)
	npc.ped_stand(delta)
	return 2


## The shut door the walk is about to go through. With the navmesh up the
## plan already routes through door links (see [method Npc._nav_layers]), so the
## door is the one on the plan, never one picked off a straight line through
## a wall. Without a navmesh plan (still baking, goal off the mesh) the
## straight line to the target is all there is.
func _door_ahead(focus: Vector3) -> Node:
	if plan_on_mesh and NpcNav.is_ready():
		return NpcNav.shut_door_on(npc.global_position, plan, plan_i, DOOR_SEEK_RANGE)
	if line_clear(npc.global_position, focus):
		return null
	return _door_between(npc.global_position, focus, DOOR_SEEK_RANGE)


## Keep working a picked door while it is shut and the target is still on
## its far side. Walking up to it replaces the plan with one to the stand-off
## point, so the plan cannot be asked again here.
func _door_still_ahead(door: Node, focus: Vector3) -> bool:
	if not is_instance_valid(door) or not bool(door.call("blocks_passage")):
		return false
	var center: Vector3 = door.call("passage_center")
	var normal: Vector3 = door.call("passage_normal")
	return normal.dot(npc.global_position - center) * normal.dot(focus - center) < 0.0


## Doors on the plan are opened with the key; the walk waits for the swing.
func _open_door_on_plan(delta: float) -> bool:
	if door_swing > 0.0:
		door_swing -= delta
		npc.ped_stand(delta)
		return true
	if not plan_on_mesh or plan.is_empty():
		return false
	var door := NpcNav.shut_door_on(npc.global_position, plan, plan_i, DOOR_REACH)
	if door == null or not door.has_method("npc_open"):
		return false
	door.call("npc_open", npc.global_position)
	_track_door(door)
	door_swing = DOOR_SWING
	npc.ped_face(door.call("passage_center"), delta)
	npc.ped_stand(delta)
	return true


func _track_door(door: Node) -> void:
	var center: Vector3 = door.call("passage_center")
	var normal: Vector3 = door.call("passage_normal")
	door_behind = door
	_door_side = signf(normal.dot(npc.global_position - center))
	_door_age = 0.0


## Shut (and lock, if it is a locking door) the door walked through, once
## clear of it and nobody is standing in the way.
func tick_door_behind(delta: float) -> void:
	if door_behind == null:
		return
	if not is_instance_valid(door_behind) or not bool(door_behind.get("is_open")):
		door_behind = null
		return
	_door_age += delta
	var center: Vector3 = door_behind.call("passage_center")
	var normal: Vector3 = door_behind.call("passage_normal")
	var side := signf(normal.dot(npc.global_position - center))
	var gap := Vector2(npc.global_position.x - center.x, npc.global_position.z - center.z).length()
	var through := side != _door_side and side != 0.0
	# Stopped just past it (a seat by the door): shut it anyway after a moment.
	var settled := _door_age > DOOR_SETTLE and npc._state != 1
	if (through and (gap >= DOOR_CLEAR or settled)) or _door_age > DOOR_FORGET:
		if not npc._someone_near(center, 1.1):
			door_behind.call("npc_close", true)
			door_behind = null
		elif _door_age > DOOR_FORGET * 2.0:
			door_behind = null


## Server: taken away mid-walk, leave the door as it was.
func close_door_behind_now() -> void:
	if NetUtil.is_server(npc) and door_behind != null and is_instance_valid(door_behind) and not npc.is_dead() \
			and bool(door_behind.get("is_open")) and npc._panic_left <= 0.0:
		door_behind.call("npc_close", true)
	door_behind = null


func _door_between(from: Vector3, to: Vector3, max_dist: float) -> Node:
	if not npc.is_inside_tree():
		return null
	var best: Node = null
	var best_d := max_dist
	for node: Node in npc.get_tree().get_nodes_in_group(&"swing_door"):
		if not node.has_method("separates") or not node.call("separates", from, to):
			continue
		var center: Vector3 = node.call("passage_center")
		var dist := Vector2(center.x - from.x, center.z - from.z).length()
		if dist >= best_d:
			continue
		best_d = dist
		best = node
	return best


## Hunting [param target] (last seen at [param dest]) with others: run to this
## body's own slot on a ring [param stand_off] m (or wider) round [param dest]
## and lean off the other hunters on the way ([ChaseSpread]), so a pack does
## not stack into one body. [param stand_off] < 0: no slot (a cover run, a
## march), only the lean.
func hunt(target: Node3D, dest: Vector3, delta: float, speed: float,
		stand_off: float = -1.0) -> void:
	_spread_frame = Engine.get_physics_frames()
	chase(ChaseSpread.goal(npc, target, dest, stand_off), delta, speed)
	# Arriving brakes over a few frames: no glide into a body alongside.
	npc.velocity = ChaseSpread.clear_velocity(npc, npc.velocity)


## Hunting but standing (a swing, a shot): keeps this body in the pack
## ([ChaseSpread]) so its ring slot holds and the others lean off it, and
## sidesteps when another hunter stands on top of it. Call after the brake.
func hunt_hold(target: Node3D, dest: Vector3, stand_off: float = -1.0) -> void:
	_spread_frame = Engine.get_physics_frames()
	ChaseSpread.goal(npc, target, dest, stand_off)
	var shove := ChaseSpread.push(npc)
	if shove.length() > ChaseSpread.HOLD_PUSH:
		# Away from the crowd, but never into a body right beside.
		var step := ChaseSpread.separate(npc, shove.normalized()) * minf(shove.length(), 1.0) \
			* ChaseSpread.HOLD_STEP_SPEED
		npc.velocity = Vector3(step.x, npc.velocity.y, step.z)
	else:
		npc.velocity = ChaseSpread.clear_velocity(npc, npc.velocity)


func chase(dest: Vector3, delta: float, speed: float) -> void:
	var to_dest := dest - npc.global_position
	var rise := to_dest.y
	to_dest.y = 0.0
	# Standing under someone on the floor above is not "arrived": keep the real
	# height so the planner routes up the stairs instead of stopping here.
	if to_dest.length() < 0.7 and absf(rise) < 1.2:
		npc.ped_stand(delta)
		return
	follow_plan(dest, delta, speed)


## Steer along the cached plan to [param dest], replanning when the goal
## drifts or the plan goes stale. Shared by chase, flee, and pathed walks.
## [param dest] keeps its height so multi-floor goals plan via the navmesh.
func follow_plan(dest: Vector3, delta: float, speed: float) -> void:
	if npc.opens_doors() and _open_door_on_plan(delta):
		return
	if _tick_detour(dest, delta):
		return
	if _detour_waiting(dest):
		# No way round for now (or the mesh is about to change): wait here
		# facing the goal, never walk the old plan into the boxes.
		npc.ped_face(dest, delta)
		npc.ped_stand(delta)
		return
	_plan_refresh -= delta
	# A replan from a worker thread landed. A goal that has since moved on
	# drops it and asks again below.
	if _plan_job != null and _plan_job.is_done():
		var job := _plan_job
		_plan_job = null
		if job.to.distance_to(dest) <= 2.2:
			_take_plan(job.to, _finish_plan(job.to, job.path))
	# A still goal (wander spot, flee point, door) keeps its plan until it is
	# walked or blocked. A moving one (a player) replans at most every 0.4 s.
	var drift := plan_goal.distance_to(dest)
	if _plan_job == null and (plan.is_empty() or drift > 2.2 or stalled() \
			or (_plan_refresh <= 0.0 and drift > REPLAN_DRIFT)):
		if take_budget(1):
			if not plan.is_empty() or plan_goal != Vector3.ZERO:
				replans += 1
			if NpcNav.async_queries and NpcNav.is_ready():
				# Null with too many queries running: asked again next tick.
				_plan_job = NpcNav.request_path(npc.global_position, dest, npc._nav_layers())
			else:
				_take_plan(dest, _plan_now(dest))
		elif plan.is_empty():
			# Over this frame's budget with nothing planned yet: head for the
			# goal this frame and ask again on the next one.
			steer(dest, delta, speed)
			return
	if plan.is_empty() and (_plan_job != null or NpcNav.async_queries and NpcNav.is_ready()):
		# The query is still running (or could not start yet): head for the
		# goal meanwhile and pick the plan up when it lands.
		steer(dest, delta, speed)
		return
	while plan_i < plan.size():
		var wp := plan[plan_i]
		var gap := Vector2(wp.x - npc.global_position.x, wp.z - npc.global_position.z).length()
		# Something the mesh does not know (a prop) can keep the corner out of
		# reach; after half a second of no headway, move on anyway. A corner
		# cut short must not clip a footprint the rays slip past (shelf boards).
		var after := plan[plan_i + 1] if plan_i + 1 < plan.size() else dest
		if gap <= WAYPOINT_SNAP or (gap <= WAYPOINT_REACH and (stall_time > 0.5 or (_leg_clear(after)
				and NavObstacles.segment_hit(npc.global_position, after) < 0))):
			plan_i += 1
			continue
		if _detour_needed(dest, delta):
			npc.ped_stand(delta)
			return
		wp.y = npc.global_position.y
		_watch_progress(wp, delta)
		steer(wp, delta, speed, 0.0)
		return
	if (plan_partial and not line_clear(npc.global_position, dest)) or _detour_waiting(dest):
		# Nothing walkable gets closer. Wait here facing the goal instead of
		# pushing into whatever is between.
		npc.ped_face(dest, delta)
		npc.ped_stand(delta)
		return
	if _detour_needed(dest, delta):
		npc.ped_stand(delta)
		return
	_watch_progress(dest, delta)
	steer(dest, delta, speed)


## A detour is solving: the body waits for it (a frame or two). One landed:
## its corners replace the plan up to where it rejoins.
func _tick_detour(dest: Vector3, delta: float) -> bool:
	if _detour_fail_left > 0.0:
		_detour_fail_left -= delta
	if detour_job == null:
		return false
	if not detour_job.is_done():
		npc.ped_face(dest, delta)
		npc.ped_stand(delta)
		return true
	var job := detour_job
	detour_job = null
	if job.status == NavDetour.OK:
		if job.from.distance_to(npc.global_position) > 1.0:
			return false
		var now := Time.get_ticks_msec() * 0.001
		if now - _detour_streak_at > DETOUR_STREAK_SECONDS:
			_detour_streak = 0
			_detour_streak_at = now
		_detour_streak += 1
		if _detour_streak > DETOUR_STREAK:
			# Going round in circles (boxes moving under it, a plan that keeps
			# leading back in): treat it as no way through for a while.
			_detour_streak = 0
			_detour_failed = dest
			_detour_fail_left = DETOUR_RETRY
			_detour_stale = false
			return false
		plan = job.path + _detour_rest
		plan_i = 0
		reset_stall()
		_detour_leg = 0
		_detour_ver = NavObstacles.version
		_detour_check = DETOUR_RECHECK
		_detour_nudged_for = Vector3.INF
		# Only a detour to the goal itself can stop beside it.
		if job.goal.distance_to(job.to) > 0.05 and job.to.distance_to(dest) < 0.3:
			_detour_nudged_for = dest
			_detour_nudged_at = job.goal
		return false
	_detour_failed = dest
	_detour_fail_left = DETOUR_RETRY
	# The mesh is about to change (furniture just moved): wait for it rather
	# than give the goal up.
	_detour_stale = NpcNav.rebake_pending()
	return false


## The next [constant DETOUR_LOOK] m of the plan crosses a [NavObstacles]
## box (placed furniture, a standing car): asks for a detour to the first
## plan spot past it and returns true (the body waits a frame or two). Looked
## at again on a new leg, when a box is filed or moved, or every
## [constant DETOUR_RECHECK] s.
func _detour_needed(dest: Vector3, delta: float) -> bool:
	if detour_job != null:
		return true
	_detour_check -= delta
	if NavObstacles.version != _detour_ver:
		_detour_ver = NavObstacles.version
		_detour_check = minf(_detour_check, DETOUR_SOON)
	if plan_i == _detour_leg and _detour_check > 0.0:
		return false
	_detour_leg = plan_i
	_detour_check = DETOUR_RECHECK
	if _detour_waiting(dest) or not NavObstacles.any_near(npc.global_position, DETOUR_LOOK + 2.0):
		return false
	var t0 := Time.get_ticks_usec()
	var asked := _ask_detour(dest)
	obstacle_check_usec += Time.get_ticks_usec() - t0
	obstacle_checks += 1
	return asked


## [method _detour_needed] past its gates: the look ahead and the ask.
func _ask_detour(dest: Vector3) -> bool:
	var ahead := plan.slice(plan_i)
	if ahead.is_empty() or Vector2(ahead[ahead.size() - 1].x - dest.x, ahead[ahead.size() - 1].z - dest.z).length() > 0.3:
		ahead.append(dest)
	var hit := NavObstacles.path_hit(npc.global_position, ahead, 0, DETOUR_LOOK)
	if hit < 0:
		return false
	# Walk the plan from the hit leg on: the first spot clear of every pad
	# once past the box (or at the hit leg's end, for a leg that only clips a
	# corner). The plan resumes from the end of the leg that spot is on.
	var prev := npc.global_position if hit == 0 else ahead[hit - 1]
	var walked := 0.0
	var entered := false
	var target := Vector3.INF
	var resume := ahead.size()
	for k in range(hit, ahead.size()):
		var next := ahead[k]
		var span := Vector2(next.x - prev.x, next.z - prev.z).length()
		var t := 0.0
		while t <= span:
			var at := prev.lerp(next, t / maxf(span, 0.001))
			var blocked := NavObstacles.point_blocked(at)
			if blocked:
				entered = true
			elif entered or (k > hit and t <= 0.0):
				target = at
				break
			t += 0.35
		if target != Vector3.INF:
			resume = k
			break
		walked += span
		if walked > DETOUR_REJOIN_MAX:
			break
		prev = next
	if target == Vector3.INF:
		# Covered to the end: aim at the goal itself (the detour nudges it
		# off the box, or says it is walled in).
		target = dest
		resume = ahead.size()
	_detour_rest = ahead.slice(resume)
	detour_job = NpcNav.request_detour(npc.global_position, target)
	if detour_job == null:
		# Too many queries running: look again next tick.
		_detour_check = 0.0
		return false
	return true


## Tracks headway toward [param point]. Only while the body is simulated at
## full rate: far LOD ticks move a single physics step per think.
func _watch_progress(point: Vector3, delta: float) -> void:
	if npc._lod != 0:
		return
	var gap := Vector2(point.x - npc.global_position.x, point.z - npc.global_position.z).length()
	if _stall_at == Vector3.INF or _stall_at.distance_squared_to(point) > 0.25:
		_stall_at = point
		_stall_best = gap
		stall_time = 0.0
		return
	if gap < _stall_best - 0.2:
		_stall_best = gap
		stall_time = 0.0
	else:
		stall_time += delta


func stalled() -> bool:
	return stall_time >= WALK_STALL_SECONDS


func reset_goal_progress() -> void:
	_goal_best = INF
	_goal_still = 0.0


## True once a walk to [param goal] has gone [constant GOAL_STUCK_SECONDS]
## without headway. The plan's own stall check replans along the same line
## when furniture the navmesh missed is in the way; this one gives up.
func goal_stuck(goal: Vector3, delta: float) -> bool:
	var gap := Vector2(goal.x - npc.global_position.x, goal.z - npc.global_position.z).length()
	if gap < _goal_best - 0.3:
		_goal_best = gap
		_goal_still = 0.0
		return false
	_goal_still += delta
	return _goal_still >= GOAL_STUCK_SECONDS


func reset_stall() -> void:
	_stall_at = Vector3.INF
	_stall_best = INF
	stall_time = 0.0


func _take_plan(dest: Vector3, path: PackedVector3Array) -> void:
	plan_goal = dest
	plan = path
	plan_i = 0
	_plan_refresh = 0.4
	reset_stall()
	_detour_leg = -1


func _plan_now(dest: Vector3) -> PackedVector3Array:
	# Navmesh first. A clear ray is not a walkable line: in the city it
	# passes over low walls and ledges, through gaps narrower than a body,
	# and across stairwells about one time in thirteen.
	return _finish_plan(dest, NpcNav.path_toward(npc.global_position, dest, npc._nav_layers()))


## The rest of [method _plan_now] once the navmesh answered with [param nav].
func _finish_plan(dest: Vector3, nav: PackedVector3Array) -> PackedVector3Array:
	plan_on_mesh = nav.size() >= 2
	plan_partial = plan_on_mesh and not NpcNav.reaches(nav, dest)
	# Within the slack of the goal but with a wall or a piece of furniture in
	# between (a spot by an outside wall reads as reached from the street
	# behind it, a shelf boxed in by others from just outside the box).
	if plan_on_mesh and not plan_partial:
		var end := nav[nav.size() - 1]
		if Vector2(end.x - dest.x, end.z - dest.z).length() > 0.6 and not line_clear(end, dest):
			plan_partial = true
	# No walkable way all the way (a shut door for someone who does not
	# breach, a goal on a car roof): the same query already ends as close as
	# the mesh gets, so go there and wait. The ray planners below would only
	# walk into the wall in between.
	if plan_on_mesh:
		return _drop_start(nav)
	# Off the mesh (car roof, unbaked room) or no mesh yet: rays only.
	# A clear ray to another floor (open mezzanine, balcony) is not a
	# walkable line either; only take the shortcut at roughly our own height.
	if absf(dest.y - npc.global_position.y) < 1.0 and line_clear(npc.global_position, dest):
		return PackedVector3Array([dest])
	# The ray planners below cost dozens of casts each.
	if not take_budget(2):
		return PackedVector3Array([dest])
	var around := plan_around_obstacle(dest)
	var via := _plan_via_sidewalk(dest)
	if around.is_empty():
		return via if not via.is_empty() else PackedVector3Array([dest])
	if via.is_empty():
		return around
	if _route_span_length(via) <= _route_span_length(around) + 1.5:
		return via
	return around


## A navmesh path starts at the mesh point nearest the body. The body is
## thinner than the baked agent, so it can stand inside the wall margin; then
## that start is the way back out and is kept, not dropped.
func _drop_start(path: PackedVector3Array) -> PackedVector3Array:
	var start := path[0]
	if Vector2(start.x - npc.global_position.x, start.z - npc.global_position.z).length() > WAYPOINT_SNAP:
		return path
	return path.slice(1)


## Shared per-physics-frame allowance for path planning across every NPC.
static func take_budget(cost: int) -> bool:
	var frame := Engine.get_physics_frames()
	if frame != _plan_frame:
		_plan_frame = frame
		_plan_left = PLAN_BUDGET
	if _plan_left < cost:
		return false
	_plan_left -= cost
	plans_asked += cost
	if PLAN_BUDGET - _plan_left > plans_worst_frame:
		plans_worst_frame = PLAN_BUDGET - _plan_left
	return true


func _route_span_length(points: PackedVector3Array) -> float:
	if points.is_empty():
		return INF
	var length := npc.global_position.distance_to(points[0])
	for i in range(1, points.size()):
		length += points[i - 1].distance_to(points[i])
	return length


func plan_around_obstacle(dest: Vector3) -> PackedVector3Array:
	var hit := ray_to(npc.global_position, dest)
	if hit.is_empty():
		return PackedVector3Array([dest])
	var n: Vector3 = hit.get("normal", Vector3.FORWARD)
	n.y = 0.0
	if n.length_squared() < 0.01:
		n = (npc.global_position - dest)
		n.y = 0.0
		if n.length_squared() < 0.01:
			return PackedVector3Array()
		n = n.normalized()
	else:
		n = n.normalized()
	var tangent := n.cross(Vector3.UP).normalized()
	var origin: Vector3 = hit.get("position", npc.global_position)
	origin.y = npc.global_position.y
	var best := PackedVector3Array()
	var best_len := INF
	for side: float in [1.0, -1.0]:
		var prev := npc.global_position + n * 0.35
		prev.y = npc.global_position.y
		var hops := PackedVector3Array()
		for step_i in range(1, 13):
			var along := float(step_i) * 2.2
			var p := origin + tangent * (along * side) + n * 0.85
			p.y = npc.global_position.y
			if not line_clear(prev, p):
				p = origin + tangent * (along * side) + n * 1.8
				p.y = npc.global_position.y
				if not line_clear(prev, p) and not line_clear(npc.global_position, p):
					break
			hops.append(p)
			if line_clear(p, dest):
				var way := hops.duplicate()
				way.append(dest)
				var length := _route_span_length(way)
				if length < best_len:
					best_len = length
					best = way
				break
			prev = p
	return best


func _plan_via_sidewalk(dest: Vector3) -> PackedVector3Array:
	if not npc.is_inside_tree():
		return PackedVector3Array()
	var best_score := INF
	var best := PackedVector3Array()
	for node: Node in npc.get_tree().get_nodes_in_group(&"npc_path"):
		var path := node as Path3D
		if path == null or path.curve == null:
			continue
		var span := path.curve.get_baked_length()
		if span < 1.0:
			continue
		var off_me := path.curve.get_closest_offset(path.to_local(npc.global_position))
		var on_me := path.to_global(path.curve.sample_baked(off_me))
		if npc.global_position.distance_to(on_me) > 22.0:
			continue
		if not line_clear(npc.global_position, on_me) \
				and npc.global_position.distance_to(on_me) > 3.5:
			continue
		var exit_off := _best_exit_offset(path, dest)
		if exit_off < 0.0:
			continue
		var on_exit := path.to_global(path.curve.sample_baked(exit_off))
		if dest.distance_to(on_exit) > 36.0:
			continue
		var along := _path_travel(path, off_me, exit_off, span)
		var score := npc.global_position.distance_to(on_me) + along \
			+ on_exit.distance_to(dest)
		if score >= best_score:
			continue
		best_score = score
		best = _sample_route_span(path, off_me, exit_off, span)
		if dest.distance_to(on_exit) > 0.8:
			best.append(dest)
	return best


func _best_exit_offset(path: Path3D, dest: Vector3) -> float:
	var span := path.curve.get_baked_length()
	var closest := path.curve.get_closest_offset(path.to_local(dest))
	var best := -1.0
	var best_score := INF
	var step := maxf(span / 20.0, 2.0)
	var t := 0.0
	while t <= span:
		var at := path.to_global(path.curve.sample_baked(t))
		if line_clear(at, dest):
			var score := dest.distance_to(at) + absf(t - closest) * 0.28
			if score < best_score:
				best_score = score
				best = t
		t += step
	return best


func _path_travel(path: Path3D, a: float, b: float, span: float) -> float:
	var direct := absf(b - a)
	if path_is_closed(path, span):
		return minf(direct, span - direct)
	return direct


func _sample_route_span(path: Path3D, from_off: float, to_off: float,
		span: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var delta := to_off - from_off
	if path_is_closed(path, span) and absf(delta) > span * 0.5:
		delta = -signf(delta) * (span - absf(delta))
	var dist := absf(delta)
	if dist < 0.4:
		out.append(path.to_global(path.curve.sample_baked(to_off)))
		return out
	var steps := clampi(ceili(dist / 3.2), 1, 12)
	for i in range(1, steps + 1):
		var raw := from_off + delta * (float(i) / float(steps))
		if path_is_closed(path, span):
			raw = fposmod(raw, span)
		else:
			raw = clampf(raw, 0.0, span)
		out.append(path.to_global(path.curve.sample_baked(raw)))
	return out


func line_clear(from: Vector3, to: Vector3) -> bool:
	return ray_to(from, to).is_empty()


## Chest ray then knee ray from [param from] to [param to] at [param from]'s
## height: the first wall, piece of furniture or car in between ({} if none).
func ray_to(from: Vector3, to: Vector3) -> Dictionary:
	var flat := Vector3(to.x, from.y, to.z)
	var hit := _cast(from + CHEST, flat + CHEST, WALL_MASK)
	if not hit.is_empty():
		return hit
	return _cast(from + KNEE, flat + KNEE, 16)


func probe_clear(dir: Vector3, reach: float) -> bool:
	var from := npc.global_position
	var to := from + dir * reach
	if not _cast(from + CHEST, to + CHEST, WALL_MASK).is_empty():
		return false
	# Couches, chair seats and low tables sit under the chest ray. PlacedProp
	# only: kerbs and stair risers are World and must not read as walls.
	return _cast(from + KNEE, to + KNEE, 16).is_empty()


# --------------------------------------------------------------------------
# Loose physics props
# --------------------------------------------------------------------------

## A body NPCs shove aside instead of walking round: a live rigid body on the
## PlacedProp layer ([WorldProp] barrels, boxes, trash bags, store boxes,
## carts). Frozen ones (stowed, pinned) and cars are not. Loose props are
## never in the navmesh ([NpcNav] bakes static bodies only) or in
## [NavObstacles] (rigid bodies are skipped).
static func is_loose(body: Object) -> bool:
	var rb := body as RigidBody3D
	return rb != null and not rb.freeze and (rb.collision_layer & 16) != 0


## One steering ray. Loose props are looked through (up to three in a row),
## except one this body could not shove ([member _stubborn_id]). The query
## object is shared: no allocation per ray.
func _cast(from: Vector3, to: Vector3, mask: int) -> Dictionary:
	var space := npc.get_world_3d().direct_space_state
	if space == null:
		return NO_HIT
	if _ray == null:
		_ray = PhysicsRayQueryParameters3D.new()
	if _self_rids.is_empty():
		_self_rids.append(npc.get_rid())
	_ray.from = from
	_ray.to = to
	_ray.collision_mask = mask
	_ray.exclude = _self_rids
	var hit := space.intersect_ray(_ray)
	if hit.is_empty() or (mask & 16) == 0:
		return hit
	var tries := 0
	while tries < 3 and not hit.is_empty() and _looks_through(hit["collider"]):
		if tries == 0:
			_skip.clear()
			_skip.append(_self_rids[0])
			if not _saw_loose:
				# Its axis and how far out its side is, for the walk round it.
				_saw_loose = true
				var at: Vector3 = hit["position"]
				var prop := hit["collider"] as Node3D
				_loose_id = prop.get_instance_id()
				_loose_at = prop.global_position
				_loose_r = clampf(Vector2(at.x - _loose_at.x, at.z - _loose_at.z).length(), 0.15, 1.2)
		_skip.append(hit["rid"])
		_ray.exclude = _skip
		hit = space.intersect_ray(_ray)
		tries += 1
	return hit


func _looks_through(body: Object) -> bool:
	if not is_loose(body):
		return false
	return body.get_instance_id() != _stubborn_id or Time.get_ticks_msec() > _stubborn_until


## Walked into a loose prop while heading [param dir] at [param speed]: shove
## it on ahead and off to its own side of the walk, so it rolls out of the
## way instead of being dribbled along. Capped under the speed a thrown prop
## knocks people over at; heavy props take a few ticks to get going.
func _push(rb: RigidBody3D, dir: Vector3, speed: float) -> void:
	_push_frame = Engine.get_physics_frames()
	_push_id = rb.get_instance_id()
	var prop := rb as WorldProp
	if (prop != null and prop.net_carried_by != 0) or rb.has_meta(&"cargo_hold"):
		return
	var right := dir.cross(Vector3.UP)
	var off := rb.global_position - npc.global_position
	var lateral := off.x * right.x + off.z * right.z
	var side := 1.0 if lateral >= 0.0 else -1.0
	if absf(lateral) < 0.08:
		side = 1.0 if (_push_id >> 3) & 1 == 0 else -1.0
	var vel := rb.linear_velocity
	var fast := vel.x * vel.x + vel.z * vel.z
	# Thrown at this body (not one an NPC just set rolling): whether it knocks
	# it over is the prop's business.
	var now := Time.get_ticks_msec()
	if fast >= WorldProp.RAGDOLL_SPEED * WorldProp.RAGDOLL_SPEED \
			and (prop == null or now - prop.shoved_msec > WorldProp.SHOVE_GRACE_MSEC):
		return
	if prop != null:
		prop.shoved_msec = now
	if fast > PUSH_SPEED_MAX * PUSH_SPEED_MAX:
		# The contact itself can kick a light prop off quicker than the cap.
		var keep := PUSH_SPEED_MAX / sqrt(fast)
		rb.linear_velocity = Vector3(vel.x * keep, vel.y, vel.z * keep)
		return
	var out := (dir + right * (side * PUSH_ASIDE)).normalized()
	var target := minf(speed + PUSH_LEAD, PUSH_SPEED_MAX)
	var have := vel.x * out.x + vel.z * out.z
	if have >= target:
		return
	rb.sleeping = false
	rb.apply_central_impulse(out * ((target - have) * minf(rb.mass, PUSH_KG_PER_TICK)))
	pushes += 1


# --------------------------------------------------------------------------
# Blocked: no headway while walking
# --------------------------------------------------------------------------

## Seconds in a row this body has been trying to walk without getting
## anywhere (0 while it moves or stands on purpose). The AI on top may read
## it; the component already reacts at [constant BLOCK_SECONDS].
func blocked_seconds() -> float:
	return blocked


## Every walking tick near a player: headway over [constant BLOCK_WINDOW] s
## against what the body meant to cover. Under [constant BLOCK_PROGRESS] of
## it for [constant BLOCK_SECONDS]: [method _on_blocked].
func _watch_block(speed: float, delta: float, frame: int) -> void:
	# A fresh walk (it stood, slept or coasted since the last tick here).
	if frame - _blk_frame > 3:
		_blk_frame = frame
		_blk_at = npc.global_position
		_blk_time = 0.0
		_blk_want = 0.0
		blocked = 0.0
		return
	_blk_frame = frame
	_blk_time += delta
	_blk_want += speed * delta
	if _blk_time < BLOCK_WINDOW:
		return
	# The body's place is only read here, once a window.
	var at := npc.global_position
	var dx := at.x - _blk_at.x
	var dz := at.z - _blk_at.z
	if dx * dx + dz * dz >= _blk_want * _blk_want * BLOCK_PROGRESS * BLOCK_PROGRESS:
		blocked = 0.0
		_blk_good += 1
		if _blk_good >= 4:
			_blk_tries = 0
			_lane_tries = 0
	else:
		_blk_good = 0
		blocked += _blk_time
		if blocked >= BLOCK_SECONDS:
			_on_blocked()
	_blk_at = at
	_blk_time = 0.0
	_blk_want = 0.0


## No headway for [constant BLOCK_SECONDS]. A prop that would not budge
## counts as a wall for a while. On a lane: leave it for the navmesh
## ([method _lane_blocked]). On a plan or a chase: a way round found with
## rays ([method plan_around_obstacle], it sees what the navmesh does not),
## else a step to the open side, then a fresh plan from there. After
## [constant BLOCK_TRIES] in a row the walk reads as stalled and the AI on
## top gives the goal up or picks another.
func _on_blocked() -> void:
	blocked = 0.0
	blocks += 1
	if Engine.get_physics_frames() - _push_frame <= 12:
		_stubborn_id = _push_id
		_stubborn_until = Time.get_ticks_msec() + STUBBORN_MSEC
	if route != null and Engine.get_physics_frames() - _lane_frame <= 1:
		if on_route_detour():
			# The way round was no good either.
			route_detour = PackedVector3Array()
			_lane_job = null
			_route_detour_cool = 1.0
			_lane_tries += 1
			if _lane_tries >= 2:
				_lane_tries = 0
				_lane_turn_back()
		elif not _lane_blocked(true):
			_lane_turn_back()
		return
	if _aim == Vector3.INF:
		return
	# A hunter in a pack is held back by the others ([ChaseSpread] leans and
	# ring slots), which reads as no headway: only a wall or a prop it has
	# been against counts.
	var frame := Engine.get_physics_frames()
	if frame - _spread_frame <= ChaseSpread.KEEP_FRAMES and frame - _wall_frame > BLOCK_WALL_TICKS:
		return
	var now := Time.get_ticks_msec()
	if now < _blk_rest_until:
		stall_time = WALK_STALL_SECONDS
		return
	_blk_tries += 1
	if _blk_tries > BLOCK_TRIES:
		# Nothing worked: leave it to the AI, and no more ray planners for a
		# while (a hunter kept out for good would ask every second).
		_blk_tries = 0
		_blk_rest_until = now + BLOCK_REST_MSEC
		stall_time = WALK_STALL_SECONDS
		return
	if not take_budget(2):
		# Every ray planner this frame is spoken for: look again next window.
		_blk_tries -= 1
		blocked = BLOCK_SECONDS - BLOCK_WINDOW
		return
	var way := plan_around_obstacle(_aim)
	if way.size() < 2 and not plan.is_empty() and plan[plan.size() - 1].distance_to(_aim) > 0.5:
		way = plan_around_obstacle(plan[plan.size() - 1])
	if way.size() >= 2:
		way.resize(way.size() - 1)
	else:
		way = _side_hop()
	if way.is_empty():
		return
	_escape = way
	_escape_i = 0
	_escape_left = NpcNav.path_length(way, npc.global_position) / maxf(npc.walk_speed, 1.0) + 2.0
	reset_stall()


## One step to whichever side is open, alternating with each try.
func _side_hop() -> PackedVector3Array:
	var to_aim := _aim - npc.global_position
	to_aim.y = 0.0
	if to_aim.length_squared() < 0.01:
		return PackedVector3Array()
	var dir := to_aim.normalized()
	var flip := 1.0 if _blk_tries % 2 == 1 else -1.0
	for deg: float in SIDE_HOPS:
		var hint := dir.rotated(Vector3.UP, deg_to_rad(deg * flip))
		if probe_clear(hint, 1.3):
			return PackedVector3Array([npc.global_position + hint * 1.1])
	return PackedVector3Array()


## The escape's corners replace this tick's steering (whatever mode set it).
## Returns false once it is walked or timed out; the plan starts over from
## here.
func _walk_escape(delta: float, speed: float) -> bool:
	_escape_left -= delta
	while _escape_left > 0.0 and _escape_i < _escape.size():
		var wp := _escape[_escape_i]
		var to := Vector3(wp.x - npc.global_position.x, 0.0, wp.z - npc.global_position.z)
		var gap := to.length()
		if gap <= 0.4:
			_escape_i += 1
			continue
		var dir := _avoid_walls(to / gap, minf(1.15, gap + 0.35))
		dir = _slide_off_wall(dir, to)
		npc.velocity = Vector3(dir.x * speed, npc.velocity.y, dir.z * speed)
		npc.set_world_yaw(lerp_angle(npc.world_yaw(), atan2(-dir.x, -dir.z), 1.0 - exp(-8.0 * delta)))
		reset_stall()
		return true
	_escape_left = 0.0
	_escape = PackedVector3Array()
	# The old plan started behind whatever was in the way.
	plan = PackedVector3Array()
	plan_i = 0
	_plan_job = null
	return false


# --------------------------------------------------------------------------
# Lanes: blocked ahead, off onto the navmesh and back
# --------------------------------------------------------------------------

## The lane ahead is shut (a wall across it, a prop that will not move, a
## bump): asks the navmesh for a walk to the lane [constant LANE_REJOIN] m on
## ([method _take_lane_path] takes the answer). False when nothing could be
## asked (the lane ends, a cool-down): the caller turns back.
## [param bumped]: the body is against it, so it stands while the answer is
## on its way; a look-ahead hit keeps walking.
func _lane_blocked(bumped: bool) -> bool:
	if _lane_job != null or on_route_detour():
		return true
	# Out of every player's view the old turn-around is all it takes.
	if _route_detour_cool > 0.0 or npc._lod != 0 or not NpcNav.is_ready():
		return false
	var path := route as Path3D
	if path == null or path.curve == null:
		return false
	var span := path.curve.get_baked_length()
	var off := _route_ahead(path, span, LANE_REJOIN)
	if off < 0.0:
		return false
	if not take_budget(1):
		return true
	var goal := route_sample(path, off)
	_lane_rejoin = off
	_lane_wait = bumped
	lane_escapes += 1
	if NpcNav.async_queries:
		_lane_job = NpcNav.request_path(npc.global_position, goal, npc._nav_layers())
		return true
	_take_lane_path(goal, NpcNav.path_toward(npc.global_position, goal, npc._nav_layers()))
	return true


## The navmesh's walk to the lane ahead. It only counts when it gets there
## without a long way round; and the mesh may not know what is in the way,
## so a first leg the rays cannot see along is swapped for a ray-found way
## round ([method plan_around_obstacle]). No way: turn back.
func _take_lane_path(goal: Vector3, found: PackedVector3Array) -> void:
	var here := npc.global_position
	var straight := Vector2(goal.x - here.x, goal.z - here.z).length()
	var way := PackedVector3Array()
	if found.size() >= 2 and NpcNav.reaches(found, goal) \
			and NpcNav.path_length(found, here) <= maxf(straight * 3.0, straight + 12.0):
		way = _drop_start(found)
		var first := way[0] if not way.is_empty() else goal
		# Along the lane's own slope (a flat ray reads stairs as a wall).
		if not _cast(here + CHEST, first + CHEST, WALL_MASK).is_empty():
			way = plan_around_obstacle(goal)
			if way.size() < 2:
				way = PackedVector3Array()
	if way.is_empty():
		_lane_turn_back()
		return
	route_detour = way
	_route_detour_i = 0
	_route_rejoin = _lane_rejoin
	_route_detour_left = NpcNav.path_length(way, here) / maxf(npc.walk_speed, 0.5) + 6.0
	_lane_looks = 0


## No way on along the lane: back the way it came (the old bump-and-turn).
func _lane_turn_back() -> void:
	route_dir *= -1.0
	pick_route_side(false)
	_route_detour_cool = 3.0
	_lane_looks = 0
	route_stuck = 0.0


## Every [constant LANE_PROBE_EVERY] s near a player: is the lane
## [constant LANE_PROBE_AHEAD] m on in plain sight (one chest ray following
## the lane's own slope; loose props are looked through)? Two misses in a
## row and the lane counts as blocked.
func _probe_lane(path: Path3D, span: float, delta: float) -> void:
	_lane_probe -= delta
	if _lane_probe > 0.0:
		return
	_lane_probe = LANE_PROBE_EVERY
	if npc._lod != 0 or _lane_job != null or _route_detour_cool > 0.0:
		return
	var off := _route_ahead(path, span, LANE_PROBE_AHEAD)
	if off < 0.0:
		_lane_looks = 0
		return
	var at := route_sample(path, off)
	var from := npc.global_position
	# The body's height plus the lane's own rise over the look (stairs, ramps).
	at.y = from.y + at.y - path.to_global(path.curve.sample_baked(clampf(route_offset, 0.0, span))).y
	# Walls and furniture only: standing cars are [NavObstacles] boxes
	# ([method _look_down_route]) and a passing one is gone in a moment.
	if _cast(from + CHEST, at + CHEST, 1 | 16).is_empty():
		_lane_looks = 0
		return
	_lane_looks += 1
	if _lane_looks >= 2:
		_lane_looks = 0
		if not _lane_blocked(false):
			# Nothing to ask (cool-down): the bump check still turns it back.
			_lane_probe = 1.5
