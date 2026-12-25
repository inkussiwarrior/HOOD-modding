class_name RifleViewmodel
extends PistolViewmodel

## First-person rifle arms. Same sway, aim blend and one-shots as the pistol;
## the rifle is full-auto ([member ItemData.automatic]).

const RIFLE_SCENE := preload("res://assets/FirstPersonAnims/Rifle/Base_Rifle.glb")
const RIFLE_GUN_ALBEDO := "res://assets/FirstPersonAnims/Rifle/textures/Rifle_01_Albedo.png"
const RIFLE_ID := &"rifle"

const RIFLE_CLIPS := {
	&"idle": preload("res://assets/FirstPersonAnims/Rifle/Rifle_Idle.glb"),
	&"walk": preload("res://assets/FirstPersonAnims/Rifle/Rifle_Walk.glb"),
	&"fire": preload("res://assets/FirstPersonAnims/Rifle/Rifle_Fire.glb"),
	&"reload": preload("res://assets/FirstPersonAnims/Rifle/Rifle_Reload.glb"),
	&"draw": preload("res://assets/FirstPersonAnims/Rifle/Rifle_Draw.glb"),
	&"aim_start": preload("res://assets/FirstPersonAnims/Rifle/Rifle_Aim_Start.glb"),
	&"aim_idle": preload("res://assets/FirstPersonAnims/Rifle/Rifle_Aim_Idle.glb"),
	&"aim_fire": preload("res://assets/FirstPersonAnims/Rifle/Rifle_Aim_Fire.glb"),
}


func _weapon_id() -> StringName:
	return RIFLE_ID


func _clip_files() -> Dictionary:
	return RIFLE_CLIPS


func _model_scene() -> PackedScene:
	return RIFLE_SCENE


func _gun_albedo() -> String:
	return RIFLE_GUN_ALBEDO
