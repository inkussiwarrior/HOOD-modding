class_name Cookware
extends Node3D

## The cooking half of a pan or pot pickup ([ItemPickup] builds this for items
## in [constant KitchenCatalog.COOKWARE]). It owns a small [StorageVolume] in
## the bowl, so food dropped in settles and rides along when the pan is
## carried, plus the sizzle loop and steam.
##
## A [Stove] marks it hot while it sits on a lit burner ([method set_heat] on
## every peer). Hot and empty: hot-oil simmer. Hot with food: frying, steam,
## and the server browns / cooks the food ([method cook_tick]).

var volume: StorageVolume
var item_id: StringName = &""

var _hot := false
var _lid_open := true
var _sound: AudioStreamPlayer3D
var _sound_id: StringName = &""
var _steam: CPUParticles3D
var _anim: AnimationPlayer
var _lid_anim: StringName = &""


## [param model] is the pickup's posed model; [param host] the pickup body.
func setup(id: StringName, model: Node3D) -> void:
	item_id = id
	name = "Cookware"
	var spec := KitchenCatalog.cookware_spec(id)
	var center: Vector3 = spec.get("center", Vector3.ZERO)
	position = model.position + center
	volume = StorageVolume.new()
	volume.name = "Bowl"
	volume.size = spec.get("size", Vector3(0.2, 0.1, 0.2))
	volume.open_faces = StorageVolume.Face.TOP
	volume.entry_margin = float(spec.get("margin", 0.15))
	volume.wall_thickness = 0.02
	volume.open_check = func() -> bool: return _lid_open
	add_child(volume)
	_lid_anim = StringName(spec.get("lid", &""))
	if _lid_anim != &"":
		for node: Node in model.find_children("*", "AnimationPlayer", true, false):
			_anim = node as AnimationPlayer
			break
		_pose_lid(true)
	_sound = KitchenAudio.make_player(&"simmer", -8.0, 14.0)
	_sound.name = "Sizzle"
	add_child(_sound)
	_steam = _make_steam(Vector3(volume.size.x, 0.02, volume.size.z))
	_steam.position = Vector3.UP * volume.size.y * 0.5
	add_child(_steam)


func has_lid() -> bool:
	return _lid_anim != &"" and _anim != null


func is_lid_open() -> bool:
	return _lid_open


func set_lid_open(open: bool) -> void:
	if _lid_open == open:
		return
	_lid_open = open
	if volume != null:
		volume.wake()
	_pose_lid(false)


func is_hot() -> bool:
	return _hot


## Every peer: the burner under this pan is lit (or not).
func set_heat(on: bool) -> void:
	_hot = on
	_refresh_fx()


## Food resting in the bowl (stored or still settling).
func foods() -> Array[ItemPickup]:
	var out: Array[ItemPickup] = []
	if volume == null:
		return out
	for body: Variant in volume.stored_bodies():
		var pickup := body as ItemPickup
		if pickup != null and _is_food(pickup):
			out.append(pickup)
	return out


## Server: [param dt] seconds of heat for everything in the bowl.
func cook_tick(dt: float) -> void:
	if not _hot:
		return
	for food: ItemPickup in foods():
		food.add_cook_time(dt)
	_refresh_fx()


func to_save_contents() -> Array:
	return volume.to_save_array() if volume != null else []


func restore_contents(rows: Variant) -> void:
	if volume != null:
		volume.restore_from_save(rows)


## Server: the pan went into a pocket (its food is saved on the slot), so the
## food bodies in the bowl go too.
func clear_contents() -> void:
	if volume != null:
		volume.clear_stowed()


func _process(_delta: float) -> void:
	# Food arriving or leaving changes the sound; cheap enough to poll.
	if _hot:
		_refresh_fx()


func _refresh_fx() -> void:
	var frying := _hot and not foods().is_empty()
	var want := &"" if not _hot else (&"fry" if frying else &"simmer")
	if want != _sound_id:
		_sound_id = want
		if want == &"":
			_sound.stop()
		else:
			_sound.stream = KitchenAudio.stream(want)
			_sound.volume_db = -4.0 if frying else -12.0
			_sound.play(randf() * KitchenAudio.LOOP_SECONDS)
	_steam.emitting = frying
	set_process(_hot)


func _pose_lid(snap: bool) -> void:
	if _anim == null or not _anim.has_animation(_lid_anim):
		return
	# The lid clip lifts it at the half-way point and sets it back after.
	KitchenCatalog.play_toggle(_anim, _lid_anim, _lid_open, true, snap)


func _is_food(pickup: ItemPickup) -> bool:
	var item := ItemDB.get_item(pickup.item_id)
	return item != null and item.is_food()


func _make_steam(extent: Vector3) -> CPUParticles3D:
	var steam := CPUParticles3D.new()
	steam.name = "Steam"
	steam.emitting = false
	steam.amount = 14
	steam.lifetime = 1.4
	steam.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	steam.emission_box_extents = extent * 0.5
	steam.direction = Vector3.UP
	steam.spread = 12.0
	steam.gravity = Vector3(0.0, 0.25, 0.0)
	steam.initial_velocity_min = 0.25
	steam.initial_velocity_max = 0.45
	steam.scale_amount_min = 0.6
	steam.scale_amount_max = 1.4
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.3))
	curve.add_point(Vector2(0.4, 1.0))
	curve.add_point(Vector2(1.0, 0.0))
	steam.scale_amount_curve = curve
	var puff := QuadMesh.new()
	puff.size = Vector2(0.09, 0.09)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.albedo_color = Color(0.92, 0.92, 0.9, 0.35)
	mat.vertex_color_use_as_albedo = true
	puff.material = mat
	steam.mesh = puff
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 1, 0.6))
	fade.set_color(1, Color(1, 1, 1, 0.0))
	steam.color_ramp = fade
	return steam
