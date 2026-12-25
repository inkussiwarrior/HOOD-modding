class_name VendorGuard
extends Node

## Host-only watchdog that keeps shop staff at their posts.
##
## Every map-placed, pinned [Npc] that [method Npc.keeps_post] (shopkeepers:
## `*_vendor` archetypes and the Turf shops' keepers; archetype rows with
## `keeps_post`: scrapper, Gardener, Lenny, casino staff, bartenders) is filed
## when the session starts with its post: where it stands and which way it
## faces then. Nothing is keyed by path or scene, so a vendor moved to another
## building is covered wherever it stands.
##
## A killed one's body clears as any corpse (fade at [constant
## Npc.BODY_CLEAR_SECONDS]), but the node is kept: [method Npc._server_vacate]
## hides it at its post instead of freeing it, so its path, shop links,
## stock, shelves and dialogue stay the same. [constant DEAD_SECONDS] after the
## kill, once nobody sees the post, [method Npc.server_restore_post] stands it
## back up there, alive and facing its counter. Staff whose archetype row
## has `respawn_seconds` ([method Npc.post_respawn_seconds]: the Gardener,
## whom the grow story and Pack It Up need) are stood back up that long after
## the kill instead, mid-ragdoll and in plain sight, checked every frame.
##
## One that fled (a robbery, a 911 call, a knock-down) and calmed down walks
## back after [constant CALM_SECONDS] (opening shut doors on the way). Still
## off its post after [constant AWAY_SECONDS], or too far to walk, it is put
## back as soon as nobody sees it or the post.
##
## Unseen: no player within [constant NEAR_SEEN] of the post (or the body),
## and none within [constant SIGHT_RANGE] who faces it with a clear line.
## Checked every [constant CHECK_SECONDS] (cheap distance tests; the sight
## rays only for a body that is due). Clients see the restore through the
## placed-body rules ([method NetInterest._placed_state] carries `vacant`).
## Dead staff were never saved (the map places them), so there is nothing
## to save here.

const CHECK_SECONDS := 1.0
## New placed staff (a building streamed in late) are picked up this often.
const RESCAN_SECONDS := 20.0
## A killed one stands back at the post this long after the kill (the body
## has cleared by then), once nobody sees it.
const DEAD_SECONDS := 90.0
## Off the post by more than this (flat metres, or 1.5 m up / down) is away.
const AWAY_RADIUS := 1.0
## Calm and away this long: walk back.
const CALM_SECONDS := 15.0
## Away this long (calm or not, walked or not): put back, once unseen.
const AWAY_SECONDS := 100.0
## Further than this from the post: no walk back, only the unseen put-back.
const WALK_RANGE := 45.0
const NEAR_SEEN := 14.0
const SIGHT_RANGE := 60.0
## Cosine of the half view cone that counts as looking (about 70 degrees).
const SIGHT_COS := 0.34
## Eye height over a player's view point, chest height over the post.
const EYE_UP := 1.6
const BODY_UP := 1.0

static var current: VendorGuard

## A filed post.
class Post:
	var npc: Npc
	var at := Vector3.ZERO
	var yaw := 0.0
	## Guard clock when the kill was seen, or -1.
	var down_at := -1.0
	## Guard clock when it was first seen off the post, or -1.
	var away_at := -1.0
	## Guard clock since it has been calm (not busy) off the post, or -1.
	var calm_at := -1.0
	## [method Npc.post_respawn_seconds]: > 0 stands it back up that long
	## after the kill, body cleared or not, seen or not (checked every frame).
	var quick := 0.0

var _posts: Dictionary = {}  # Npc -> Post
## The filed posts with a [member Post.quick] respawn (the Gardener).
var _quick: Array[Post] = []
## Seconds since the session started (smoke fast-forwards it, [method advance]).
var _clock := 0.0
var _check_left := CHECK_SECONDS
var _rescan_left := RESCAN_SECONDS
## Totals since the session started (smoke reads these).
var restored_dead := 0
var restored_away := 0
var walked_back := 0


## Server: the guard for this session, made on first use.
static func ensure(world: Node) -> VendorGuard:
	if world == null or not Net.is_server():
		return null
	if current != null and is_instance_valid(current) and current.is_inside_tree():
		return current
	var made := VendorGuard.new()
	made.name = "VendorGuard"
	world.add_child(made)
	made.rescan()
	return made


## True when the session's guard keeps [param npc] at a post (its corpse is
## vacated, not freed).
static func keeps(npc: Npc) -> bool:
	return current != null and is_instance_valid(current) and current._posts.has(npc)


## The post filed for [param npc]: {at, yaw}, or {} when it has none.
static func post_of(npc: Npc) -> Dictionary:
	if not keeps(npc):
		return {}
	var post: Post = current._posts[npc]
	return {"at": post.at, "yaw": post.yaw}


func _enter_tree() -> void:
	current = self


func _exit_tree() -> void:
	if current == self:
		current = null


## Files every placed staff body under the world not filed yet, at the spot
## it stands on now.
func rescan() -> void:
	var world := get_parent()
	if world == null or not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var npc := node as Npc
		if npc == null or _posts.has(npc) or not _guarded(npc, world):
			continue
		var post := Post.new()
		post.npc = npc
		post.at = npc.global_position
		post.yaw = npc.world_yaw()
		post.quick = npc.post_respawn_seconds()
		_posts[npc] = post
		if post.quick > 0.0:
			_quick.append(post)
		npc.home_position = post.at
		npc.post_yaw = post.yaw
		npc.tree_exiting.connect(_forget.bind(npc), CONNECT_ONE_SHOT)


func _guarded(npc: Npc, world: Node) -> bool:
	return npc.owner != null and world.is_ancestor_of(npc) and npc.pinned \
		and not npc.is_dead() and not npc.is_queued_for_deletion() and npc.keeps_post()


func _forget(npc: Npc) -> void:
	var post: Post = _posts.get(npc)
	if post != null:
		_quick.erase(post)
	_posts.erase(npc)


func post_count() -> int:
	return _posts.size()


func _physics_process(delta: float) -> void:
	_clock += delta
	# Quick respawns (the Gardener) are timed to the frame, not the 1 s check.
	for post: Post in _quick:
		if is_instance_valid(post.npc) and post.npc.is_inside_tree() and post.npc.is_dead():
			_check(post)
	_check_left -= delta
	if _check_left > 0.0:
		return
	_check_left = CHECK_SECONDS
	_rescan_left -= CHECK_SECONDS
	if _rescan_left <= 0.0:
		_rescan_left = RESCAN_SECONDS
		rescan()
	check_all()


## Smoke / debug: moves the guard clock on by [param seconds] and checks now.
func advance(seconds: float) -> void:
	_clock += seconds
	check_all()


func check_all() -> void:
	for npc: Npc in _posts.keys():
		if is_instance_valid(npc) and npc.is_inside_tree():
			_check(_posts[npc])


func _check(post: Post) -> void:
	var npc := post.npc
	if npc.is_dead():
		post.away_at = -1.0
		post.calm_at = -1.0
		if post.down_at < 0.0:
			post.down_at = _clock
		if post.quick > 0.0:
			# Story staff (the Gardener): back on his feet at the post right
			# away, the same node, so the ragdoll ends and no corpse stays.
			if _clock - post.down_at >= post.quick:
				npc.server_restore_post(post.at, post.yaw)
				post.down_at = -1.0
				restored_dead += 1
			return
		# The body is still lying there (dragged, searched, fading): wait.
		if not npc.is_vacant() or _clock - post.down_at < DEAD_SECONDS:
			return
		if _seen(post.at, post.at):
			return
		npc.server_restore_post(post.at, post.yaw)
		post.down_at = -1.0
		restored_dead += 1
		return
	post.down_at = -1.0
	var off := npc.global_position - post.at
	var flat := Vector2(off.x, off.z).length()
	if flat <= AWAY_RADIUS and absf(off.y) < 1.5:
		post.away_at = -1.0
		post.calm_at = -1.0
		return
	if post.away_at < 0.0:
		post.away_at = _clock
	var calm := not npc.is_busy() and not npc.is_hands_up()
	if not calm:
		post.calm_at = -1.0
	elif post.calm_at < 0.0:
		post.calm_at = _clock
	if _clock - post.away_at >= AWAY_SECONDS and calm and not _seen(post.at, npc.global_position):
		npc.server_restore_post(post.at, post.yaw)
		post.away_at = -1.0
		post.calm_at = -1.0
		restored_away += 1
		return
	if calm and not npc.is_returning_to_post() and flat <= WALK_RANGE \
			and _clock - post.calm_at >= CALM_SECONDS:
		npc.server_walk_to_post()
		walked_back += 1


## True when a player is near [param post] or [param body], or can see
## either from where they stand.
func _seen(post: Vector3, body: Vector3) -> bool:
	var space: PhysicsDirectSpaceState3D = null
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not player.is_inside_tree():
			continue
		var view := player.view_position()
		for spot: Vector3 in [post, body]:
			var gap := spot - view
			var dist := gap.length()
			if dist <= NEAR_SEEN:
				return true
			if dist > SIGHT_RANGE:
				continue
			var ahead := -player.global_basis.z
			ahead.y = 0.0
			var flat := Vector3(gap.x, 0.0, gap.z)
			if ahead.length_squared() > 0.0001 and flat.length_squared() > 0.0001 \
					and ahead.normalized().dot(flat.normalized()) < SIGHT_COS:
				continue
			if space == null:
				# The guard's viewport has no world of its own (world_3d is
				# null there): the player's world is the game's.
				space = player.get_world_3d().direct_space_state
			var params := PhysicsRayQueryParameters3D.create(view + Vector3.UP * EYE_UP,
				spot + Vector3.UP * BODY_UP)
			params.collision_mask = 1
			if space.intersect_ray(params).is_empty():
				return true
	return false
