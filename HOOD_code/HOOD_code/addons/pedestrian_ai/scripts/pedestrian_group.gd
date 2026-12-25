class_name PedestrianGroup
extends RefCounted

## Leader + followers that share a sidewalk. Cops use this as a pair;
## mafia as a crew of 3–4.

var id: StringName = &"crowd"
var role: int = PedestrianCatalog.Role.SOLO
var members: Array[Node] = []
var route: Node = null
var huddling := false
var huddle_left := 0.0


func setup(group_id: StringName, group_role: int, walkers: Array, path: Node) -> void:
	id = group_id
	role = group_role
	route = path
	members.clear()
	for walker: Variant in walkers:
		var node := walker as Node
		if node != null:
			members.append(node)


func leader() -> Node:
	_prune()
	return members.front() if not members.is_empty() else null


func index_of(actor: Node) -> int:
	return members.find(actor)


func offset_for(actor: Node) -> Vector3:
	return PedestrianCatalog.formation_offset(maxi(index_of(actor), 0))


func center() -> Vector3:
	_prune()
	var acc := Vector3.ZERO
	var n := 0
	for walker: Node in members:
		var body := walker as Node3D
		if body == null:
			continue
		acc += body.global_position
		n += 1
	if n == 0:
		return Vector3.ZERO
	return acc / float(n)


func max_lag() -> float:
	var lead := leader() as Node3D
	if lead == null:
		return 0.0
	var best := 0.0
	for walker: Node in members:
		var body := walker as Node3D
		if body == null or body == lead:
			continue
		best = maxf(best, body.global_position.distance_to(lead.global_position))
	return best


func any_busy() -> bool:
	if huddling:
		return true
	for walker: Node in members:
		if not is_instance_valid(walker):
			continue
		if walker.has_method("is_busy") and bool(walker.call("is_busy")):
			return true
	return false


func can_huddle() -> bool:
	if huddling or role != PedestrianCatalog.Role.GROUP:
		return false
	_prune()
	if members.size() < 2:
		return false
	for walker: Node in members:
		if walker == null or not is_instance_valid(walker):
			return false
		if walker.has_method("ped_can_huddle") and not bool(walker.call("ped_can_huddle")):
			return false
	return true


func begin_huddle(seconds: float) -> void:
	if not can_huddle():
		return
	huddling = true
	huddle_left = maxf(seconds, 3.0)
	var mid := center()
	var spoke := false
	for walker: Node in members:
		if walker.has_method("ped_begin_talk"):
			walker.call("ped_begin_talk")
		if not spoke and walker.has_method("say_line"):
			var kind := StringName(walker.get("archetype"))
			walker.call("say_line", DialogueBank.random_line(kind, "ambient"))
			spoke = true
	# Face the huddle, not a leftover walk heading.
	for walker: Node in members:
		if walker.has_method("ped_face"):
			walker.call("ped_face", mid, 1.0)


func tick_huddle(delta: float) -> void:
	if not huddling:
		return
	huddle_left -= delta
	if huddle_left <= 0.0:
		end_huddle()


func end_huddle() -> void:
	if not huddling:
		return
	huddling = false
	huddle_left = 0.0
	for walker: Node in members:
		if is_instance_valid(walker) and walker.has_method("ped_end_huddle"):
			walker.call("ped_end_huddle")


func notify_chase(target: Node) -> void:
	if huddling:
		end_huddle()
	for walker: Node in members:
		if not is_instance_valid(walker):
			continue
		if walker.has_method("join_chase"):
			walker.call("join_chase", target)


func drop(actor: Node) -> void:
	members.erase(actor)
	if huddling and members.size() < 2:
		end_huddle()


func _prune() -> void:
	var living: Array[Node] = []
	for walker: Node in members:
		if is_instance_valid(walker) and not walker.is_queued_for_deletion():
			if walker.has_method("is_dead") and bool(walker.call("is_dead")):
				continue
			living.append(walker)
	members = living
	if huddling and members.size() < 2:
		end_huddle()
