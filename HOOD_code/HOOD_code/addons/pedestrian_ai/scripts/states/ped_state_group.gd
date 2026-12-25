class_name PedStateGroup
extends PedestrianState

## Leader walks the spline; followers hold formation. A huddle stops
## everyone and faces the crew center.


func update(delta: float) -> void:
	if actor == null:
		_fallback(delta)
		return
	var group: PedestrianGroup = actor.get("ped_group") as PedestrianGroup
	if group == null:
		_fallback(delta)
		return
	group._prune()
	var lead := group.leader()
	if lead == null:
		_fallback(delta)
		return
	if group.huddling:
		if lead == actor:
			group.tick_huddle(delta)
		if not group.huddling:
			return
		if actor.has_method("ped_stand"):
			actor.call("ped_stand", delta)
		if actor.has_method("ped_begin_talk"):
			actor.call("ped_begin_talk")
		if actor.has_method("ped_face"):
			actor.call("ped_face", group.center(), delta)
		return
	if lead == actor:
		if group.max_lag() > 5.5 and actor.has_method("ped_stand"):
			actor.call("ped_stand", delta)
			return
		if actor.has_method("ped_tick_route"):
			actor.call("ped_tick_route", delta)
		return
	if actor.has_method("ped_keep_formation"):
		actor.call("ped_keep_formation", delta, lead, group.offset_for(actor))


func _fallback(delta: float) -> void:
	if brain != null:
		brain.wander()
	elif actor != null and actor.has_method("ped_tick_route"):
		actor.call("ped_tick_route", delta)
