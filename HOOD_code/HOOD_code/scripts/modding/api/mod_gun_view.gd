extends PistolViewmodel

## First-person view of a mod's gun (`hood.weapons`): the game's own
## [PistolViewmodel] machinery (clips, aim, sway, flash, smoke, reload,
## holster); only the arms, the gun and the clips come from the mod.

var gun_id: StringName
## idle walk fire reload draw aim_start aim_idle aim_fire -> PackedScene (a clip holder)
var clips: Dictionary = {}
## The arms rig (with its mesh) the clips move.
var arms_scene: PackedScene
## The gun, held on [member attach_bone] of the arms.
var gun_scene: PackedScene
## A path load() resolves to the gun's albedo ("" = keep the model's own).
var gun_albedo_path := ""
var attach_bone := "hand_item_r"
var gun_offset := Transform3D.IDENTITY
## The barrel tip in the gun's space (INF = the far end of its longest side).
var muzzle_point := Vector3.INF
## A last tweak of the arms after they are framed on the eye.
var model_offset := Transform3D.IDENTITY

var _eye_skel: Skeleton3D
var _eye_bone := -1
var _turn := Basis.IDENTITY
var _hand_bones: Array[int] = []
var _facing_known := false


func _weapon_id() -> StringName:
	return gun_id


func _clip_files() -> Dictionary:
	return clips


func _model_scene() -> PackedScene:
	return arms_scene


func _gun_albedo() -> String:
	return gun_albedo_path


## Arm meshes take the player's skin like the game's guns; the mod's gun keeps
## its own look unless it gave an albedo.
func _style_meshes() -> void:
	var arms := load(ARM_ALBEDO) as Texture2D
	var gun: Texture2D = null
	if gun_albedo_path != "" and ResourceLoader.exists(gun_albedo_path):
		gun = load(gun_albedo_path) as Texture2D
	for node: Node in find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if String(mi.name).to_lower().contains("arm"):
			_style_arm_mesh(mi, arms)
			continue
		if gun != null:
			mi.material_override = RetroStyle.textured_material(gun)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	set_skin_tone(skin_tone())


func _ensure_model() -> void:
	_model = get_node_or_null(^"Model") as Node3D
	if _model != null:
		return
	_model = arms_scene.instantiate() as Node3D
	_model.name = "Model"
	add_child(_model)
	for cam: Node in _model.find_children("*", "Camera3D", true, false):
		cam.queue_free()
	var arms := _skeleton_with(_model, attach_bone)
	if arms != null and gun_scene != null:
		var mount := BoneAttachment3D.new()
		mount.name = "GunMount"
		arms.add_child(mount)
		mount.bone_name = attach_bone
		var gun := gun_scene.instantiate() as Node3D
		gun.name = "Gun"
		gun.transform = gun_offset
		mount.add_child(gun)
		_put_muzzle(gun)
	_frame_on_eye()


## The Muzzle marker at the barrel tip ([member muzzle_point], or the far end
## of the gun's longest side), on the gun itself so it follows the hand.
func _put_muzzle(gun: Node3D) -> void:
	var tip := muzzle_point
	var axis := Vector3(1, 0, 0)
	if tip == Vector3.INF:
		var box := AABB()
		var first := true
		for node: Node in gun.find_children("*", "MeshInstance3D", true, false):
			var mesh := node as MeshInstance3D
			var part := _local_xform(gun, mesh) * mesh.get_aabb()
			box = part if first else box.merge(part)
			first = false
		if first:
			return
		var i := box.get_longest_axis_index()
		axis = Vector3.ZERO
		axis[i] = 1.0
		tip = box.get_center()
		tip[i] = box.end[i]
	var marker := Marker3D.new()
	marker.name = "Muzzle"
	marker.gizmo_extents = 0.08
	var up := Vector3.UP if absf(axis.dot(Vector3.UP)) < 0.9 else Vector3.BACK
	marker.transform = Transform3D(Basis.looking_at(axis, up), tip)
	gun.add_child(marker)
	_muzzle_marker = marker


static func _local_xform(root: Node3D, node: Node3D) -> Transform3D:
	var out := Transform3D.IDENTITY
	var at: Node = node
	while at != null and at != root:
		if at is Node3D:
			out = (at as Node3D).transform * out
		at = at.get_parent()
	return out


## FPS rigs carry a "camera" bone: it is kept on the player's eye so the clips
## look as their author made them, and the rig is turned to face where the
## hands are once a clip moves them (FBX rigs often face +Z or +X).
func _frame_on_eye() -> void:
	var skel := _skeleton_with(_model, "camera")
	if skel == null:
		_model.transform = model_offset
		return
	_eye_skel = skel
	_eye_bone = skel.find_bone("camera")
	for bone_name: String in ["hand_r", "hand_l", "hand.R", "hand.L", "hand_item_r"]:
		var i := skel.find_bone(bone_name)
		if i >= 0:
			_hand_bones.append(i)
	_pin_eye()


func _process(delta: float) -> void:
	super._process(delta)
	if visible:
		_pin_eye()


func _pin_eye() -> void:
	if _eye_skel == null or _eye_bone < 0 or _model == null or not is_instance_valid(_eye_skel):
		return
	var to_model := _local_xform(_model, _eye_skel)
	var eye: Vector3 = to_model * _eye_skel.get_bone_global_pose(_eye_bone).origin
	if not _facing_known and not _hand_bones.is_empty():
		var hands := Vector3.ZERO
		var rest := Vector3.ZERO
		for i: int in _hand_bones:
			hands += to_model * _eye_skel.get_bone_global_pose(i).origin
			rest += to_model * _eye_skel.get_bone_global_rest(i).origin
		if hands.distance_to(rest) > 0.01:
			var ahead := hands / _hand_bones.size() - eye
			ahead.y = 0.0
			if ahead.length() > 0.0001:
				_turn = Basis.looking_at(ahead.normalized(), Vector3.UP).inverse()
				_facing_known = true
	_model.transform = model_offset * Transform3D(_turn, -(_turn * eye))


static func _skeleton_with(root: Node, bone_name: String) -> Skeleton3D:
	if root == null:
		return null
	for node: Node in root.find_children("*", "Skeleton3D", true, false):
		if (node as Skeleton3D).find_bone(bone_name) >= 0:
			return node
	return null
