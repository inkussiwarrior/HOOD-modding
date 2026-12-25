class_name CigarettePack
extends Node3D

## Pack of cigarettes model ([code]assets/items/Cigarettes.glb[/code]). With
## [member open] on (the hand scene), the lid ([code]Box Cigarrate Head[/code],
## pivot on its hinge) flips up as the pack comes out; dropped packs stay shut.

const LID_PATTERN := "*Head*"  # NO_TRANSLATE
const LID_DEGREES := 40.0
const LID_SECONDS := 0.22

@export var open := false

var _lid: Node3D
var _lid_rest := Basis.IDENTITY


func _ready() -> void:
	_lid = find_child(LID_PATTERN, true, false) as Node3D
	if _lid == null or not open:
		return
	_lid_rest = _lid.basis
	var tween := create_tween()
	tween.tween_method(_pose_lid, 0.0, 1.0, LID_SECONDS)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## [param amount] 0 shut, 1 open. The lid runs from its hinge toward model -X;
## a turn about its own -Y lifts the free edge.
func _pose_lid(amount: float) -> void:
	_lid.basis = _lid_rest * Basis(Vector3.UP, -deg_to_rad(LID_DEGREES) * amount)
