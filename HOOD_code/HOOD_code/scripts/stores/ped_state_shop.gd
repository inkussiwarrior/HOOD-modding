class_name PedStateShop
extends PedestrianState

## Store customer ([Stores]): walk in, look at a shelf or two, pay at the
## counter, walk out and despawn. Runs on the server's [PedestrianBrain].

const BROWSE_SECONDS := Vector2(2.5, 5.5)
const PAY_SECONDS := 2.2
const GIVE_UP_SECONDS := 100.0
## A stop the layout walls in is skipped: at once when no walk reaches it
## ([method Npc.ped_goal_blocked]), after this long standing or pushing in
## place (under [constant STOP_STUCK_MOVE] m), or after
## [constant STOP_MAX_SECONDS] on one stop. Skipping the counter means leaving
## without buying; the way out, despawning.
const STOP_STUCK_SECONDS := 6.0
const STOP_STUCK_MOVE := 0.6
const STOP_MAX_SECONDS := 45.0

var business: StringName = &""
var _points: Array[Vector3] = []
var _looks: Array[Vector3] = []
var _counter_index := -1
var _index := 0
var _wait := 0.0
var _look := Vector3.ZERO
var _age := 0.0
var _still_at := Vector3.INF
var _still_time := 0.0
var _stop_time := 0.0
## Stops skipped so far, "<index>:blocked" or "<index>:stuck" (probes, smoke).
var skipped: Array[String] = []


## [param points] runs entrance -> browse spots -> counter -> entrance.
## [param looks] is what to face at each stop (same length).
func _init(business_id: StringName, points: Array[Vector3], looks: Array[Vector3], counter_index: int) -> void:
	business = business_id
	_points = points
	_looks = looks
	_counter_index = counter_index


func update(delta: float) -> void:
	var npc := actor as Npc
	if npc == null or _points.is_empty():
		return
	_age += delta
	if _age > GIVE_UP_SECONDS:
		_leave()
		return
	if _wait > 0.0:
		_wait -= delta
		npc.ped_stand(delta)
		npc.ped_face(_look, delta)
		return
	if _index >= _points.size():
		_leave()
		return
	if _walled_in(npc, delta):
		skipped.append("%d:%s" % [_index, "blocked" if npc.ped_goal_blocked(_points[_index]) else "stuck"])
		_skip_stop()
		return
	if not npc.ped_walk_toward(_points[_index], delta):
		return
	_reset_stop()
	_look = _looks[_index] if _index < _looks.size() else _points[_index]
	if _index == _counter_index:
		Stores.server_customer_paid(business, npc)
		_wait = PAY_SECONDS
	elif _index < _points.size() - 1 and _index > 0:
		_wait = randf_range(BROWSE_SECONDS.x, BROWSE_SECONDS.y)
	_index += 1
	if _index >= _points.size():
		_leave()


## The current stop cannot be walked to. A long way round (moving, if not
## closer) is not stuck.
func _walled_in(npc: Npc, delta: float) -> bool:
	if npc.ped_goal_blocked(_points[_index]):
		return true
	_stop_time += delta
	if _still_at == Vector3.INF or npc.global_position.distance_to(_still_at) > STOP_STUCK_MOVE:
		_still_at = npc.global_position
		_still_time = 0.0
	else:
		_still_time += delta
	return _still_time >= STOP_STUCK_SECONDS or _stop_time >= STOP_MAX_SECONDS


func _reset_stop() -> void:
	_still_at = Vector3.INF
	_still_time = 0.0
	_stop_time = 0.0


func _skip_stop() -> void:
	_reset_stop()
	if _index == _counter_index or _index >= _points.size() - 1:
		# No way to the till: out without buying. No way out: gone.
		_index = _points.size() - 1 if _index < _points.size() - 1 else _points.size()
		if _index >= _points.size():
			_leave()
		return
	_index += 1


func _leave() -> void:
	if is_instance_valid(actor) and not (actor as Node).is_queued_for_deletion():
		(actor as Node).queue_free()
