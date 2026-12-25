class_name HitTargetNpc
extends Npc

## The mark of a Hitman Contract job: an ordinary citizen loitering around
## a street spot, with a name. Spawned and tracked by [Jobs]; their death
## finishes the job. Like any citizen they panic at gunfire, and anyone who
## sees the hit may dial the cops.

var mark_name := ""


## Spawned by a job: the floor guard watches it ([member Npc.floor_guarded]),
## like a crew, so it never stays fallen through the map.
func _init() -> void:
	floor_guarded = true


## The spawn payload's `client` carries the mark's name.
func set_client(id: StringName) -> void:
	mark_name = String(id)
	if is_inside_tree():
		_apply_name()


func _apply_name() -> void:
	if mark_name.is_empty():
		return
	display_name = mark_name
	storage_label = "%s's pockets" % mark_name
	if name_tag != null:
		name_tag.text = mark_name
	if interactable != null:
		interactable.display_name = mark_name
		interactable.refresh_visuals()


func _apply_archetype() -> void:
	super._apply_archetype()
	_apply_name()


## Marks keep to themselves: nothing to talk about.
func can_talk() -> bool:
	return false
