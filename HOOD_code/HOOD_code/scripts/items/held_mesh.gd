extends Node3D

const PropMesh := preload("res://scripts/props/prop_finish.gd")

## Held view of an apartment prop. Flattens roughness the same way placed props do.


func _ready() -> void:
	PropMesh.flatten(self)
