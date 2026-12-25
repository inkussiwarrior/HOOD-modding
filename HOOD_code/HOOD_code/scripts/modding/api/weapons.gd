extends RefCounted

## `hood.weapons`: guns with their own model and clips that work like the
## game's pistol, shotgun and rifle (first-person arms and gun, aim, recoil,
## muzzle flash, reload, holster, third-person model). Models and clips are
## read from the mod's folder ([code]hood.assets[/code]): no Godot editor needed.
##
##   hood.weapons.add_gun({
##       "id": "mymod_smg",
##       "base_item": "rifle",                       # the game gun whose stats it starts from
##       "props": {"display_name": "SMG", "automatic": true, "attack_cooldown": 0.075,
##                 "magazine_size": 30, "damage": "*0.6", "ammo_item_id": &"pistol_ammo"},
##       "arms": "assets/FP_Arms.glb",               # the arms rig the clips move
##       "gun_model": "assets/SMG.glb",              # held on the arms' "hand_item_r" bone
##       "gun_albedo": "assets/SMG_Albedo.png",
##       "icon": "assets/SMG_icon.png",
##       "clips": {"idle": "...", "walk": "...", "fire": "...", "reload": "...", "draw": "...",
##                 "aim_start": "...", "aim_idle": "...", "aim_fire": "..."},
##       "gun_clips": {"fire": "...", "reload": "..."},   # the gun's own parts (bolt, magazine)
##   }, mod)
##
## Optional: "attach_bone", "gun_offset" / "view_offset" / "held_offset"
## (Transform3D), "muzzle" (Vector3 in the gun's space), "held_template"
## ("rifle" | "pistol" | "shotgun": whose third-person setup to reuse).
## The gun view is put on every player body as it spawns ([member Player.ready_hooks]).

const ModGunView := preload("res://scripts/modding/api/mod_gun_view.gd")
const CLIP_KEYS: PackedStringArray = ["idle", "walk", "fire", "reload", "draw", "aim_start", "aim_idle", "aim_fire"]
const HELD_TEMPLATES := {
	"rifle": "res://scenes/weapons/rifle.tscn",
	"pistol": "res://scenes/weapons/pistol.tscn",
	"shotgun": "res://scenes/weapons/shotgun.tscn",
}
const GAME_RIGS := {
	"rifle": "res://assets/FirstPersonAnims/Rifle/Base_Rifle.glb",
	"pistol": "res://assets/FirstPersonAnims/Pistol/Base_Pistol.glb",
	"shotgun": "res://assets/FirstPersonAnims/Shotgun/BaseShotgun.glb",
}
## Tuning copied from the game's view a mod gun stands in for.
const VIEW_TUNING: PackedStringArray = ["loco_blend_speed", "oneshot_fade_in", "oneshot_fade_out", "aim_xfade",
	"flash_scale", "sway_amount", "sway_rotation", "sway_speed", "sway_return"]

var hood
## id -> {def, dir, mod, albedo, gun_scene, arms, clips, ready, failed}
var guns: Dictionary = {}
var _hooked := false


func _init(api: Variant) -> void:
	hood = api


func add_gun(def: Dictionary, mod: Dictionary) -> ItemData:
	var mod_id := String(mod.get("id", ""))
	var dir := String(mod.get("_dir", mod.get("folder", "")))
	if not def.has("id") or not def.has("arms") or not def.get("clips") is Dictionary:
		hood.log_error("weapons.add_gun: needs id, arms and clips", mod_id)
		return null
	var id := StringName(def["id"])
	var vbase := "res://mods/%s/%s" % [mod_id, String(id).validate_filename()]
	var albedo := ""
	if def.has("gun_albedo") and hood.assets.texture(String(def["gun_albedo"]), dir, vbase + "/gun_albedo.png") != null:
		albedo = vbase + "/gun_albedo.png"
	var item: ItemData = hood.items.derive(StringName(def.get("base_item", "rifle")), id,
		def.get("props", {}) if def.get("props") is Dictionary else {}, mod_id)
	if item == null:
		return null
	if def.has("icon"):
		var icon := _icon(hood.assets.image(String(def["icon"]), dir))
		if icon != null:
			item.icon = icon
	var gun_scene: PackedScene = hood.assets.scene(String(def["gun_model"]), dir) if def.has("gun_model") else null
	var held := _held_scene(def, gun_scene, albedo, dir)
	if held != null:
		item.hand_scene = held
	guns[id] = {"def": def, "dir": dir, "mod": mod_id, "albedo": albedo, "gun_scene": gun_scene,
		"ready": false, "failed": false, "clips": {}, "arms": null}
	if not _hooked:
		_hooked = true
		Player.ready_hooks.append(_on_player)
	for body: Node in hood.get_tree().get_nodes_in_group(&"player"):
		if body is Player:
			_add_view(body as Player, id)
	hood.log_info("gun %s (%s)" % [id, item.display_name], mod_id)
	return item


## Gives the local player the gun (+ [param ammo]) and puts it in their hands
## (host only, like every give).
func give_and_equip(id: StringName, ammo: int = 60) -> bool:
	var player := hood.player() as Player
	var item := ItemDB.get_item(id)
	if player == null or item == null or not NetUtil.is_server(player):
		return false
	hood.items.give(id, 1)
	if ammo > 0 and String(item.ammo_item_id) != "":
		hood.items.give(item.ammo_item_id, ammo)
	var bag := player.inventory
	if bag == null:
		return true
	for i in bag.slots.size():
		if bag.slot_id(i) != id:
			continue
		var target := i
		if i >= Inventory.HOTBAR_SIZE:
			target = -1
			for h in Inventory.HOTBAR_SIZE:
				if bag.is_slot_empty(h):
					target = h
					break
			if target < 0:
				target = bag.selected_index
			bag.swap_slots(i, target)
		bag.set_selected(target)
		break
	return true


func _on_player(player: Player) -> void:
	for id: StringName in guns:
		_add_view(player, id)


func _add_view(player: Player, id: StringName) -> void:
	if player.camera == null:
		return
	for view: PistolViewmodel in player.extra_gun_views:
		if is_instance_valid(view) and view.handles(id):
			return
	_prepare(id)
	var g: Dictionary = guns[id]
	if not bool(g["ready"]):
		return
	var def: Dictionary = g["def"]
	var like := player.camera.get_node_or_null(^"RifleView") as Node3D
	if like == null:
		like = player.camera.get_node_or_null(^"PistolView") as Node3D
	var view: PistolViewmodel = ModGunView.new()
	view.name = "ModGun_" + String(id).validate_node_name()
	view.set(&"gun_id", id)
	view.set(&"clips", g["clips"])
	view.set(&"arms_scene", g["arms"])
	view.set(&"gun_scene", g["gun_scene"])
	view.set(&"gun_albedo_path", String(g["albedo"]))
	view.set(&"attach_bone", String(def.get("attach_bone", "hand_item_r")))
	view.set(&"gun_offset", def.get("gun_offset", Transform3D.IDENTITY) if def.get("gun_offset") is Transform3D else Transform3D.IDENTITY)
	view.set(&"muzzle_point", def.get("muzzle") if def.get("muzzle") is Vector3 else Vector3.INF)
	view.set(&"model_offset", def.get("view_offset") if def.get("view_offset") is Transform3D else Transform3D.IDENTITY)
	if like != null:
		view.transform = like.transform
		for field: String in VIEW_TUNING:
			if field in like:
				view.set(field, like.get(field))
	player.add_gun_view(view)


## Reads the arms and the clips the first time a body needs them.
func _prepare(id: StringName) -> void:
	var g: Dictionary = guns[id]
	if bool(g["ready"]) or bool(g["failed"]):
		return
	g["failed"] = true
	var def: Dictionary = g["def"]
	var dir := String(g["dir"])
	g["arms"] = hood.assets.scene(String(def["arms"]), dir)
	if g["arms"] == null:
		return
	var gun_clips: Dictionary = def.get("gun_clips", {}) if def.get("gun_clips") is Dictionary else {}
	var clips := {}
	for key: String in CLIP_KEYS:
		if not (def["clips"] as Dictionary).has(key):
			continue
		var anim: Animation = hood.assets.animation(String(def["clips"][key]), dir)
		if anim == null:
			continue
		if gun_clips.has(key):
			hood.assets.merge_animation(anim, hood.assets.animation(String(gun_clips[key]), dir))
		_keep_bone_tracks(anim)
		anim.resource_name = key
		clips[StringName(key)] = _clip_holder(anim)
	g["clips"] = clips
	g["failed"] = clips.is_empty()
	g["ready"] = not clips.is_empty()
	if bool(g["failed"]):
		hood.log_error("weapons: no usable clips for " + String(id), g["mod"])
	else:
		hood.log_info("weapons: %s ready (%d clips)" % [id, clips.size()], g["mod"])


## Only bone tracks move the view's skeletons; node tracks (cameras, empties) go.
static func _keep_bone_tracks(anim: Animation) -> void:
	for i in range(anim.get_track_count() - 1, -1, -1):
		if anim.track_get_path(i).get_subname_count() < 1:
			anim.remove_track(i)


## A clip in the shape the game's views graft from: a scene whose
## AnimationPlayer holds it ([method PistolViewmodel.take_clip]).
static func _clip_holder(anim: Animation) -> PackedScene:
	var root := Node3D.new()
	root.name = "Clip"
	var player := AnimationPlayer.new()
	player.name = "AnimationPlayer"
	root.add_child(player)
	player.owner = root
	var lib := AnimationLibrary.new()
	lib.add_animation(&"clip", anim)
	player.add_animation_library(&"", lib)
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


## Third person: the game's held-gun scene with the mod's gun in place of its model.
func _held_scene(def: Dictionary, gun_scene: PackedScene, albedo: String, dir: String) -> PackedScene:
	if gun_scene == null:
		return null
	var template := String(def.get("held_template", "rifle"))
	var base := load(String(HELD_TEMPLATES.get(template, HELD_TEMPLATES["rifle"]))) as PackedScene
	if base == null:
		return null
	var held := base.instantiate() as Node3D
	if albedo != "" and "albedo_path" in held:
		held.set(&"albedo_path", albedo)
	var old := held.get_node_or_null(^"Model") as Node3D
	var gun := gun_scene.instantiate() as Node3D
	gun.scene_file_path = ""
	gun.name = "Model"
	var k := _unit_factor(def, template, dir)
	var at := old.transform if old != null else Transform3D.IDENTITY
	var tweak: Transform3D = def.get("held_offset") if def.get("held_offset") is Transform3D else Transform3D.IDENTITY
	gun.transform = at.scaled_local(Vector3(k, k, k)) * tweak
	if old != null:
		held.remove_child(old)
		old.free()
	held.add_child(gun)
	held.move_child(gun, 0)
	gun.owner = held
	hood.assets._own(gun, held)
	var packed := PackedScene.new()
	packed.pack(held)
	held.free()
	return packed


## The game's arms rig against the mod's (forearm length), so a gun read from
## the mod's files comes out the right size next to the game's models.
func _unit_factor(def: Dictionary, template: String, dir: String) -> float:
	var mine: PackedScene = hood.assets.scene(String(def["arms"]), dir)
	var theirs := load(String(GAME_RIGS.get(template, GAME_RIGS["rifle"]))) as PackedScene
	if mine == null or theirs == null:
		return 1.0
	var a := _forearm(theirs)
	var b := _forearm(mine)
	return a / b if a > 0.0 and b > 0.0 else 1.0


static func _forearm(scene: PackedScene) -> float:
	var root := scene.instantiate()
	var out := 0.0
	for node: Node in root.find_children("*", "Skeleton3D", true, false):
		var skel := node as Skeleton3D
		var lower := skel.find_bone("lowerArm_r")
		var hand := skel.find_bone("hand_r")
		if lower < 0 or hand < 0:
			continue
		var chain := Transform3D.IDENTITY
		var at: Node = skel
		while at != null and at != root:
			if at is Node3D:
				chain = (at as Node3D).transform * chain
			at = at.get_parent()
		out = (chain * skel.get_bone_global_rest(hand).origin).distance_to(chain * skel.get_bone_global_rest(lower).origin)
		break
	root.free()
	return out


## A 128 px square icon from [param img] (kept in proportion, centred).
static func _icon(img: Image) -> Texture2D:
	if img == null or img.is_empty():
		return null
	img.convert(Image.FORMAT_RGBA8)
	var side := 128
	var w := side
	var h := int(round(float(img.get_height()) * side / img.get_width()))
	if h > side:
		h = side
		w = int(round(float(img.get_width()) * side / img.get_height()))
	img.resize(maxi(w, 1), maxi(h, 1), Image.INTERPOLATE_BILINEAR)
	var square := Image.create_empty(side, side, false, Image.FORMAT_RGBA8)
	square.blit_rect(img, Rect2i(0, 0, w, h), Vector2i(int((side - w) / 2.0), int((side - h) / 2.0)))
	return ImageTexture.create_from_image(square)
