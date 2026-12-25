class_name ChaseSpread
extends RefCounted

## Keeps a pack hunting one player from running as one body (NPC bodies do
## not collide with each other). Server only, no physics bodies, no per-pair
## work outside a 3 x 3 cell lookup:
## - Slots: within [constant FAN_RANGE] of the target, each hunter heads for
##   its own point on a ring round the target, fanned out on the side the pack
##   comes from and handed out in the pack's own left-to-right order, so paths
##   do not cross. The nearest fill the inner ring (just inside a fist's reach
##   for melee); a big pack queues on rings further out. A slot is pulled in
##   where a wall cuts it (one ray per hunter every [constant RAY_EVERY] frames).
## - Separation: every steering step of a hunter leans away from other hunters
##   closer than [constant SEP_RADIUS] (a [constant CELL] m grid built once
##   per physics frame).
## - Standing hunters (a swing, a shot) stay in the pack and sidestep off a
##   hunter on top of them ([method Npc.ped_hunt_hold]).
## A hunter joins by asking for a goal ([method Npc.ped_hunt_toward] /
## [method Npc.ped_hunt_hold]) and drops out [constant KEEP_FRAMES] physics
## frames after its last ask.

const CELL := 2.0
## Hunters closer than this lean apart while they move.
const SEP_RADIUS := 1.5
const SEP_WEIGHT := 2.0
## Closer than this a hunter takes no step toward the other body at all.
const CONTACT := 0.9
## Slots only near the target; further out the pack follows the same route
## and only separation spreads it.
const FAN_RANGE := 8.0
## The goal sits this far inside the slot (see [method goal]).
const AIM_INSIDE := 0.6
## Slot spacing on a ring: at most [constant SLOT_DEG] apart, never closer
## than [constant MIN_CHORD] m; a full ring sends the rest to the next one out.
const SLOT_DEG := 40.0
const MIN_CHORD := 0.95
## The inner ring sits this far past the pack's stand-off; each next ring
## [constant RING_GAP] further.
const RING_PAD := 0.3
const RING_GAP := 1.0
## The widest a pack fans round its target.
const FAN_MAX_DEG := 300.0
## Ring radius gunmen close to when they advance without a shot.
const GUN_STAND_OFF := 2.5
## A standing hunter shoved harder than this ([method push]) sidesteps.
const HOLD_PUSH := 0.3
const HOLD_STEP_SPEED := 1.6
## Covers the slowest far think (every 10 ticks, [constant Npc.LOD_THINK]).
const KEEP_FRAMES := 12
const RAY_EVERY := 6
## World, placed props, vehicles: a slot behind one of them is pulled in.
const WALL_MASK := 1 | 16 | 128

## Off: hunters run straight at their goal and stack, as before (smoke
## compares both, and it is a quick kill switch).
static var enabled := true
static var _frame := -1
## Npc instance id -> member row {npc, target (instance id), dest, stand_off,
## seen (physics frame), angle / radius / ring (its slot, NAN when none), cut /
## cut_frame / cut_angle (the last wall ray)}.
static var _members: Dictionary = {}
## Vector2i cell -> Array of Npc.
static var _grid: Dictionary = {}


## Where [param npc] should run to while hunting [param target] last seen at
## [param dest]: its slot on the ring, or [param dest] itself (alone, far,
## another floor, [param stand_off] < 0, or the wall leaves no room).
static func goal(npc: Npc, target: Node3D, dest: Vector3, stand_off: float) -> Vector3:
	if not enabled:
		return dest
	var id := npc.get_instance_id()
	var row: Dictionary = _members.get(id, {})
	if row.is_empty():
		row = {"angle": NAN, "radius": 0.0, "cut": INF, "cut_frame": -RAY_EVERY, "cut_angle": 0.0}
		_members[id] = row
	var now := Engine.get_physics_frames()
	row["npc"] = npc
	row["target"] = target.get_instance_id() if target != null and is_instance_valid(target) else 0
	row["dest"] = dest
	row["stand_off"] = stand_off
	row["seen"] = now
	_refresh()
	var angle := float(row["angle"])
	if stand_off < 0.0 or is_nan(angle):
		return dest
	var radius := maxf(stand_off, float(row["radius"]))
	var dir := Vector3(cos(angle), 0.0, sin(angle))
	if now - int(row["cut_frame"]) >= RAY_EVERY or absf(wrapf(angle - float(row["cut_angle"]), -PI, PI)) > 0.3:
		row["cut"] = _room(npc, dest, dir, radius)
		row["cut_frame"] = now
		row["cut_angle"] = angle
	var room := minf(radius, float(row["cut"]))
	# Aim a little inside the slot: a walk stops 0.7 m short of its goal
	# ([method Npc.ped_chase_toward]), and a fist must still reach.
	room -= AIM_INSIDE
	return dest if room < 0.5 else dest + dir * room


## [param dir] (flat, unit) leaned away from hunters within
## [constant SEP_RADIUS], and never into one closer than [constant CONTACT].
static func separate(npc: Npc, dir: Vector3) -> Vector3:
	var near := _near(npc)
	if near.is_empty():
		return dir
	var out := dir + _push_of(near) * SEP_WEIGHT
	out.y = 0.0
	# Never turn a hunter round: at worst it sidesteps.
	if out.dot(dir) < 0.0:
		out -= dir * out.dot(dir)
	out = _off_contacts(near, out)
	return out.normalized() if out.length_squared() > 0.0001 else Vector3.ZERO


## [param velocity] with no part heading into a hunter closer than
## [constant CONTACT] (a stop's glide, a sidestep).
static func clear_velocity(npc: Npc, velocity: Vector3) -> Vector3:
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	if flat.length_squared() < 0.0001:
		return velocity
	var near := _near(npc)
	if near.is_empty():
		return velocity
	flat = _off_contacts(near, flat)
	return Vector3(flat.x, velocity.y, flat.z)


## Shoulder to shoulder: no motion toward that body, only along or away.
static func _off_contacts(near: Array[Vector3], v: Vector3) -> Vector3:
	for away: Vector3 in near:
		if away.length() < CONTACT:
			var toward := -away.normalized()
			var into := v.dot(toward)
			if into > 0.0:
				v -= toward * into
	return v


## Sum of the shoves [param npc] gets from hunters (moving or standing) closer
## than [constant SEP_RADIUS]: each one away from it, 1 at the same spot,
## fading to 0 at the radius. Zero for a non-hunter or with the spread off.
static func push(npc: Npc) -> Vector3:
	return _push_of(_near(npc))


static func _push_of(near: Array[Vector3]) -> Vector3:
	var out := Vector3.ZERO
	for away: Vector3 in near:
		var d := away.length()
		out += away / maxf(d, 0.001) * (1.0 - d / SEP_RADIUS)
	return out


## Flat offsets from each hunter within [constant SEP_RADIUS] to [param npc]
## (same-spot pairs get a tiny offset split by id). Empty for a non-hunter.
static func _near(npc: Npc) -> Array[Vector3]:
	var out: Array[Vector3] = []
	if not enabled:
		return out
	_refresh()
	if not _members.has(npc.get_instance_id()):
		return out
	var here := npc.global_position
	var cell := _cell(here)
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			for other: Variant in _grid.get(cell + Vector2i(dx, dz), []):
				if other == npc or not is_instance_valid(other):
					continue
				var there := (other as Npc).global_position
				if absf(there.y - here.y) > 1.5:
					continue
				var away := Vector3(here.x - there.x, 0.0, here.z - there.z)
				var d := away.length()
				if d >= SEP_RADIUS:
					continue
				if d < 0.01:
					# Same spot: split them by id so they never agree.
					var a := float(posmod(npc.get_instance_id() * 2654435761, 6283)) * 0.001
					away = Vector3(cos(a), 0.0, sin(a)) * 0.01
				out.append(away)
	return out


## Hunters known this frame (smoke, debug).
static func count() -> int:
	_refresh()
	return _members.size()


static func _cell(at: Vector3) -> Vector2i:
	return Vector2i(floori(at.x / CELL), floori(at.z / CELL))


## Once per physics frame: drop stale hunters, rebuild the grid, hand out slots.
static func _refresh() -> void:
	var now := Engine.get_physics_frames()
	if now == _frame:
		return
	_frame = now
	_grid.clear()
	var packs: Dictionary = {}
	for id: Variant in _members.keys():
		var row: Dictionary = _members[id]
		var npc: Variant = row.get("npc")
		if not is_instance_valid(npc) or now - int(row["seen"]) > KEEP_FRAMES \
				or not (npc as Npc).is_inside_tree() or (npc as Npc).is_dead():
			_members.erase(id)
			continue
		var at := (npc as Npc).global_position
		var cell := _cell(at)
		if not _grid.has(cell):
			_grid[cell] = []
		(_grid[cell] as Array).append(npc)
		row["angle"] = NAN
		var target := int(row["target"])
		if target == 0 or float(row["stand_off"]) < 0.0:
			continue
		var dest: Vector3 = row["dest"]
		if absf(at.y - dest.y) > 1.5 or Vector2(at.x - dest.x, at.z - dest.z).length() > FAN_RANGE:
			continue
		if not packs.has(target):
			packs[target] = []
		(packs[target] as Array).append(row)
	for target: Variant in packs:
		_fan(packs[target])


## Rings [param rows] (one pack, all near their target) round the target.
static func _fan(rows: Array) -> void:
	var n := rows.size()
	if n < 2:
		return
	# The side the pack comes from: mean bearing out of the target.
	var centre: Vector3 = rows[0]["dest"]
	var mean := Vector2.ZERO
	var inner := INF
	for row: Dictionary in rows:
		var at := (row["npc"] as Npc).global_position
		var out := Vector2(at.x - centre.x, at.z - centre.z)
		row["dist"] = out.length() + float(row.get("ring", 0)) * RING_GAP * 0.5
		if out.length_squared() > 0.0001:
			mean += out.normalized()
		inner = minf(inner, float(row["stand_off"]))
	var base := mean.angle() if mean.length_squared() > 0.0001 else 0.0
	var arc := deg_to_rad(FAN_MAX_DEG)
	# The nearest take the inner ring (a ring keeps who holds it: half a ring
	# gap of slack), the rest queue on rings further out.
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["dist"]) < float(b["dist"]))
	var start := 0
	var ring := 0
	while start < n:
		var radius := inner + RING_PAD + RING_GAP * ring
		var band := rows.slice(start, mini(start + int(arc * radius / MIN_CHORD) + 1, n))
		for row: Dictionary in band:
			var at := (row["npc"] as Npc).global_position
			row["rel"] = wrapf(Vector2(at.x - centre.x, at.z - centre.z).angle() - base, -PI, PI)
		band.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return float(a["rel"]) < float(b["rel"]))
		var m := band.size()
		var step := deg_to_rad(SLOT_DEG)
		if m > 1 and step * (m - 1) > arc:
			step = arc / float(m - 1)
		for i in m:
			var row: Dictionary = band[i]
			row["angle"] = base + (float(i) - float(m - 1) * 0.5) * step
			row["radius"] = radius
			row["ring"] = ring
		start += m
		ring += 1


## How far out of [param centre] along [param dir] a body may stand: INF when
## nothing on [constant WALL_MASK] is within [param radius], else up to 0.45 m
## short of the hit.
static func _room(npc: Npc, centre: Vector3, dir: Vector3, radius: float) -> float:
	if not npc.is_inside_tree():
		return INF
	var space := npc.get_world_3d().direct_space_state
	if space == null:
		return INF
	var lift := Vector3.UP * 0.9
	var params := PhysicsRayQueryParameters3D.create(centre + lift, centre + lift + dir * radius, WALL_MASK)
	params.exclude = [npc.get_rid()]
	var hit := space.intersect_ray(params)
	if hit.is_empty():
		return INF
	var at: Vector3 = hit["position"]
	return Vector2(at.x - centre.x, at.z - centre.z).length() - 0.45
