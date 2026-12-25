extends SkeletonModifier3D

## Runs last (after the ragdoll simulator): folds severed limbs into their
## joint ([method CharacterVisual.apply_limb_cuts]).

var host: CharacterVisual


func _process_modification() -> void:
	if host != null:
		host.apply_limb_cuts(get_skeleton())
