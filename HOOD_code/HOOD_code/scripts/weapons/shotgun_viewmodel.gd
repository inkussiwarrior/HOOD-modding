class_name ShotgunViewmodel
extends PistolViewmodel

## First-person shotgun arms. Same sway, aim blend and one-shots as the pistol.
## Holster is the `draw` clip in reverse — add that clip and it just works.

const SHOTGUN_SCENE := preload("res://assets/FirstPersonAnims/Shotgun/BaseShotgun.glb")
const SHOTGUN_ARM_ALBEDO := "res://assets/FirstPersonAnims/Arms/textures/arms_01.png"
const SHOTGUN_GUN_ALBEDO := "res://assets/FirstPersonAnims/Shotgun/textures/Shotgun_01_Albedo.png"
const SHOT_ALBEDO := "res://assets/FirstPersonAnims/Shotgun/textures/Projectiles_Albedo.png"
const SHOTGUN_ID := &"shotgun"

const SHOTGUN_CLIPS := {
	&"idle": preload("res://assets/FirstPersonAnims/Shotgun/Shotgun_Idle.glb"),
	&"walk": preload("res://assets/FirstPersonAnims/Shotgun/Shotgun_Walk.glb"),
	&"fire": preload("res://assets/FirstPersonAnims/Shotgun/Shotgun_Fire.glb"),
	&"reload": preload("res://assets/FirstPersonAnims/Shotgun/Shotgun_Reload.glb"),
	&"draw": preload("res://assets/FirstPersonAnims/Shotgun/Shotgun_Draw.glb"),
	&"aim_start": preload("res://assets/FirstPersonAnims/Shotgun/Shotgun_AimStart.glb"),
	&"aim_idle": preload("res://assets/FirstPersonAnims/Shotgun/Shotgun_AimLoop.glb"),
	&"aim_fire": preload("res://assets/FirstPersonAnims/Shotgun/Shotgun_Aim_Fire.glb"),
}


func _weapon_id() -> StringName:
	return SHOTGUN_ID


func _clip_files() -> Dictionary:
	return SHOTGUN_CLIPS


func _model_scene() -> PackedScene:
	return SHOTGUN_SCENE


func _ensure_model() -> void:
	super._ensure_model()
	if _model == null:
		return
	for node: Node in _model.find_children("*", "Camera3D", true, false):
		var cam := node as Camera3D
		if cam == null:
			continue
		cam.current = false
		cam.visible = false


func _style_meshes() -> void:
	var arms := load(SHOTGUN_ARM_ALBEDO) as Texture2D
	var gun := load(SHOTGUN_GUN_ALBEDO) as Texture2D
	var shot := load(SHOT_ALBEDO) as Texture2D
	for node: Node in find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null:
			continue
		var leaf := String(mi.name).to_lower()
		var tex := gun
		if leaf.contains("projectile") or leaf.contains("buck"):
			tex = shot
		elif leaf.begins_with("arms"):
			_style_arm_mesh(mi, arms)
			continue
		if tex != null:
			mi.material_override = RetroStyle.textured_material(tex)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	set_skin_tone(_skin_tone)
