extends SkeletonModifier3D

## Runs after the AnimationTree so look offsets sit on top of idle / walk / hold.

var host: CharacterVisual


func _process_modification() -> void:
	if host != null:
		host.apply_aim_to_skeleton(get_skeleton())
