extends Node3D

## First-person / world gun. Drag [node Muzzle] in the editor to set
## where tracers leave the barrel. Shoot plays [member fire_clip] if set,
## otherwise Recoil / Shotgun_Shoot / Fire / Shoot / Pump, or the only
## non-Reset clip on the imported AnimationPlayer.

const DEFAULT_ALBEDO := "res://assets/FirstPersonAnims/Pistol/textures/Pistol_01_Albedo.png"

@export_file("*.png") var albedo_path: String = DEFAULT_ALBEDO
## Clip to play on fire. Leave empty to pick Recoil / Shotgun_Shoot / etc.
@export var fire_clip: StringName = &""
## Muzzle flash size, the pistol's = 1 ([MuzzleFlash]).
@export var flash_scale: float = 1.0

var _anim: AnimationPlayer
var _recoil_clip: StringName = &""
var _smoke: GPUParticles3D
var _smoke_tween: Tween
var _flash: MuzzleFlash


func _ready() -> void:
	_style_meshes()
	_bind_anim()
	_ensure_smoke()


func muzzle_global() -> Vector3:
	var marker := get_node_or_null(^"Muzzle") as Node3D
	if marker != null:
		return marker.global_position
	return global_position


func play_recoil() -> bool:
	puff_muzzle()
	if _anim == null or _recoil_clip == &"":
		_bind_anim()
	if _anim == null or _recoil_clip == &"":
		return false
	_anim.stop()
	_anim.play(_recoil_clip)
	_anim.seek(0.0, true)
	return true


## One shot's flash on the Muzzle marker and the slow heat-haze smoke from
## the barrel. Safe to call without a recoil clip.
func puff_muzzle() -> void:
	flash_muzzle()
	_ensure_smoke()
	if _smoke == null:
		return
	_smoke.emitting = true
	_smoke.restart()
	if _smoke_tween != null and _smoke_tween.is_valid():
		_smoke_tween.kill()
	_smoke_tween = create_tween()
	_smoke_tween.tween_interval(0.9)
	_smoke_tween.tween_callback(func() -> void:
		if is_instance_valid(_smoke):
			_smoke.emitting = false
	)


## The shot's [MuzzleFlash] (made on the first shot, reused after).
func flash_muzzle() -> void:
	if _flash == null or not is_instance_valid(_flash):
		var muzzle := get_node_or_null(^"Muzzle") as Node3D
		if muzzle == null:
			return
		_flash = MuzzleFlash.attach(muzzle, 1.0, flash_scale)
	_flash.fire()


func muzzle_flash() -> MuzzleFlash:
	return _flash if is_instance_valid(_flash) else null


func _bind_anim() -> void:
	_anim = find_child("AnimationPlayer", true, false) as AnimationPlayer
	_recoil_clip = &""
	if _anim == null:
		return
	if _anim.is_playing():
		_anim.stop()
	_recoil_clip = _resolve_fire_clip(_anim)
	if _recoil_clip != &"":
		_anim.stop()


func _resolve_fire_clip(player: AnimationPlayer) -> StringName:
	if fire_clip != &"":
		var named := _match_clip(player, String(fire_clip))
		if named != &"":
			return named
	for want in ["shotgun_shoot", "recoil", "fire", "shoot", "pump"]:
		var found := _find_clip(player, want)
		if found != &"":
			return found
	for name: String in player.get_animation_list():
		var leaf := name.get_file().to_lower()
		if leaf == "reset" or leaf == "idle" or leaf.begins_with("reset"):
			continue
		return StringName(name)
	return &""


func _match_clip(player: AnimationPlayer, want: String) -> StringName:
	if want.is_empty():
		return &""
	if player.has_animation(want):
		return StringName(want)
	return _find_clip(player, want)


func _find_clip(player: AnimationPlayer, want: String) -> StringName:
	var needle := want.to_lower()
	for name: String in player.get_animation_list():
		var leaf := name.get_file().to_lower()
		if leaf == needle or name.to_lower().ends_with("/" + needle):
			return StringName(name)
	for name: String in player.get_animation_list():
		if name.to_lower().contains(needle):
			return StringName(name)
	return &""


func _ensure_smoke() -> void:
	if _smoke != null and is_instance_valid(_smoke):
		return
	var muzzle := get_node_or_null(^"Muzzle") as Node3D
	if muzzle == null:
		return
	_smoke = GPUParticles3D.new()
	_smoke.name = "MuzzleSmoke"
	_smoke.amount = 36
	_smoke.lifetime = 1.6
	_smoke.explosiveness = 0.08
	_smoke.randomness = 0.45
	_smoke.fixed_fps = 18
	_smoke.interpolate = true
	_smoke.local_coords = false
	_smoke.emitting = false
	_smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_smoke.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_smoke.visibility_aabb = AABB(Vector3(-0.6, -0.3, -0.6), Vector3(1.2, 1.4, 1.2))
	_smoke.extra_cull_margin = 2.0

	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.014, 0.014)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.vertex_color_use_as_albedo = true
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.albedo_color = Color(0.92, 0.9, 0.86, 0.7)
	mesh.material = mat
	_smoke.draw_pass_1 = mesh

	var proc := ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	proc.emission_sphere_radius = 0.004
	proc.direction = Vector3(0.0, 1.0, -0.12)
	proc.spread = 20.0
	proc.initial_velocity_min = 0.22
	proc.initial_velocity_max = 0.48
	proc.gravity = Vector3(0.0, 0.38, 0.0)
	proc.damping_min = 0.55
	proc.damping_max = 1.1
	proc.tangential_accel_min = -0.12
	proc.tangential_accel_max = 0.12
	proc.turbulence_enabled = true
	proc.turbulence_noise_strength = 0.55
	proc.turbulence_noise_scale = 2.4
	proc.turbulence_noise_speed = Vector3(0.15, 0.35, 0.12)
	proc.turbulence_influence_min = 0.08
	proc.turbulence_influence_max = 0.22
	proc.scale_min = 0.35
	proc.scale_max = 0.75
	var scale_curve := Curve.new()
	scale_curve.add_point(Vector2(0.0, 0.35))
	scale_curve.add_point(Vector2(0.45, 1.0))
	scale_curve.add_point(Vector2(1.0, 1.35))
	var scale_tex := CurveTexture.new()
	scale_tex.curve = scale_curve
	proc.scale_curve = scale_tex
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.2, 0.7, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 0.86, 0.62, 0.55),
		Color(0.86, 0.84, 0.8, 0.42),
		Color(0.72, 0.72, 0.7, 0.18),
		Color(0.62, 0.62, 0.6, 0.0),
	])
	var ramp := GradientTexture1D.new()
	ramp.gradient = grad
	proc.color_ramp = ramp
	_smoke.process_material = proc
	muzzle.add_child(_smoke)


func _style_meshes() -> void:
	var path := albedo_path if not albedo_path.is_empty() else DEFAULT_ALBEDO
	var albedo := load(path) as Texture2D
	for node: Node in find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null:
			continue
		var leaf := String(mi.name).to_lower()
		# Rigs shared with the first-person view also carry the arms.
		if leaf.contains("projectile") or leaf.contains("shell") or leaf.contains("bullet") \
				or leaf.begins_with("arms"):
			mi.visible = false
			continue
		mi.material_override = RetroStyle.textured_material(albedo)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
