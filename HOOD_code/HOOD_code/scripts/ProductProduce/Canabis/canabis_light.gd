class_name CanabisLight
extends StaticBody3D

## Grow light: a floor stand on four legs with the lamp at the top shining
## down. It stands on the bare floor or snaps over a pot (the build ghost uses
## [member ItemData.stands_over]); origin at the bottom centre. Wired and
## live, it lights every pot under it ([method covers_pot]).
##
## Old saves hold the wall-hung bar lamp. Those load as that lamp, with its
## old reach over pots ([constant MODEL_WALL]); destroying one refunds a
## Grow Light kit, which builds as the stand.

const WATTS := CanabisIds.LIGHT_WATTS
const MODEL_STAND := "stand"
const MODEL_WALL := "wall"
const WALL_MODEL_PATH := "res://assets/ProduceProducts/Canabis/Canabis_Light.glb"

## Pots whose origin is in this box (light's local space) grow. The stand's
## box is the floor between its legs; the wall lamp's is its old grow volume
## grown by half a pot.
const STAND_COVER := AABB(Vector3(-0.44, -0.3, -0.44), Vector3(0.88, 1.6, 0.88))
const WALL_COVER := AABB(Vector3(-1.84, -3.16, -0.18), Vector3(3.66, 3.27, 1.18))
## The stand's power socket: on the back face of the hood, level with the lamp
## panel, so the cable runs up to the light (the scene's PowerInlet matches).
const INLET_AT := Vector3(0.18, 2.6, 0.36)
## The stand's lamp: the panel's bottom sits at 2.615 m, clear of a stage-4
## plant in a pot (top 2.51 m) with 10 cm to spare. Range, cone and energy
## light the soil and the floor as the old 1.87 m lamp did (Godot's 1/d falloff).
const GLOW_AT := 2.6
const GLOW_RANGE := 3.93
const GLOW_ANGLE := 43.0
const GLOW_ENERGY := 4.1
## A sprinkler frame ([WaterSprinkler], [member ItemData.rim_of] this group)
## mounts this far up the stand (1.65-1.84 m, a little over the middle of the
## 2.73 m legs), between the legs with its clamps on them, well under the
## lamp. A stage-4 plant (top 2.51 m) grows through it: of the heights from
## 1.3 to 2.0 m this one has the fewest leaf faces crossing the bars and
## heads (8 of 344 at every quarter turn of the pot).
const FRAME_AT := 1.65

## Hand-placed grow lights in a level: burn without a wire or fuse box and
## draw no power from the household circuit.
@export var always_powered: bool = false

var _circuit_live: bool = false
var _model_kind := MODEL_STAND
var _cover := STAND_COVER
var _glow: Light3D
var _interact: Interactable
var _panel: MeshInstance3D

static var _panel_off: StandardMaterial3D


func _ready() -> void:
	add_to_group(PlacedProp.GROUP)
	add_to_group(CanabisIds.GROUP_LIGHT)
	set_meta(&"prop_item_id", CanabisIds.LIGHT)
	collision_layer = 16
	collision_mask = 0
	if _saved_model() == MODEL_WALL:
		_become_wall_lamp()
	_ensure_collision()
	_ensure_inlet()
	_ensure_glow()
	_ensure_interact()
	_panel = get_node_or_null(^"Model/LampPanel") as MeshInstance3D
	_circuit_live = always_powered
	_apply_power()


## Which look this lamp was saved with. Fresh builds have no state: the stand.
func _saved_model() -> String:
	if not has_meta(&"save_state"):
		return MODEL_STAND
	var state: Variant = get_meta(&"save_state")
	if typeof(state) != TYPE_DICTIONARY:
		return MODEL_STAND
	return String((state as Dictionary).get("model", MODEL_STAND))


## Save rows written before the stand have no `model`: they are the wall
## lamp. [SaveGame] runs every restored grow light row through this.
static func restored_state(state: Variant) -> Dictionary:
	var row: Dictionary = (state as Dictionary).duplicate() if typeof(state) == TYPE_DICTIONARY else {}
	if not row.has("model"):
		row["model"] = MODEL_WALL
	return row


func is_wall_lamp() -> bool:
	return _model_kind == MODEL_WALL


## Swaps the stand for the old wall bar: its model, body, inlet and reach.
func _become_wall_lamp() -> void:
	_model_kind = MODEL_WALL
	_cover = WALL_COVER
	for path: String in ["Model", "LegShapeFL", "LegShapeFR", "LegShapeBL", "LegShapeBR"]:  # NO_TRANSLATE
		var old := get_node_or_null(path)
		if old != null:
			remove_child(old)
			old.free()
	var packed := load(WALL_MODEL_PATH) as PackedScene
	if packed != null:
		var model := packed.instantiate() as Node3D
		model.name = "Model"
		add_child(model)
	var shape := get_node_or_null(^"Shape") as CollisionShape3D
	if shape != null:
		var box := BoxShape3D.new()
		box.size = Vector3(3.192285, 0.22, 0.76921386)
		shape.shape = box
		shape.position = Vector3(0.013134658, 0.12, 0.40848196)
	var inlet := get_node_or_null(^"PowerInlet") as Node3D
	if inlet != null:
		inlet.position = Vector3(-1.626104, 0.08, 0.39248392)


func watt_usage() -> int:
	return WATTS if _circuit_live and not always_powered else 0


func set_circuit_live(live: bool) -> void:
	_circuit_live = live or always_powered
	_apply_power()


func is_powered() -> bool:
	return _circuit_live


## Live and [param pot] stands under the lamp. A shape test, not an area:
## Jolt areas do not see static bodies (pots), and nothing ticks while idle.
func covers_pot(pot: Node) -> bool:
	return _circuit_live and over_pot(pot)


## [param pot] stands under the lamp ([constant STAND_COVER]), lit or not:
## the pots a sprinkler frame on this light waters.
func over_pot(pot: Node) -> bool:
	if pot == null or not is_instance_valid(pot) or not is_inside_tree():
		return false
	var at := pot as Node3D
	if at == null or not at.is_inside_tree():
		return false
	return _cover.has_point(to_local(at.global_position))


## No pot whose origin is further than this from the lamp's can be [method
## over_pot]: the cover box's farthest corner at the lamp's scale (a little
## over). A cheap distance test first, before the box test (a sprinkler frame
## looks through every pot each spray).
func cover_reach() -> float:
	var far := 0.0
	for i in 8:
		far = maxf(far, _cover.get_endpoint(i).length())
	var b := global_basis
	return far * maxf(b.x.length(), maxf(b.y.length(), b.z.length())) + 0.01


## Where a sprinkler frame mounts ([member ItemData.rim_of]): the stand's own
## pose, [constant FRAME_AT] up, wherever it is aimed.
func rim_pose(_aim: Vector3) -> Transform3D:
	var turn := global_basis.orthonormalized()
	return Transform3D(turn, global_position + turn.y * FRAME_AT)


## The mount pose ([method rim_pose]) lies exactly this far from the stand's
## origin (up its own unit axis): a frame further from the origin than this
## plus its match distance is on another stand, without working the pose out.
func rim_reach() -> float:
	return FRAME_AT


## Only the stand takes a sprinkler frame; the old wall lamp has no legs.
func takes_rim() -> bool:
	return not is_wall_lamp()


func _ensure_collision() -> void:
	if get_node_or_null("Shape") != null:
		return
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var box := BoxShape3D.new()
	box.size = Vector3(1.0, 0.16, 1.0)
	col.shape = box
	col.position.y = 2.7
	add_child(col)


func _ensure_inlet() -> void:
	if get_node_or_null("PowerInlet") != null:
		return
	var inlet := CircuitNode.new()
	inlet.name = "PowerInlet"
	inlet.kind = &"load"
	inlet.port_count = 1
	inlet.item_id = CanabisIds.LIGHT
	inlet.world_fixture = true
	inlet.port_height = 0.12
	inlet.position = INLET_AT
	add_child(inlet)
	var port := Marker3D.new()
	port.name = "Port"
	port.position = Vector3(0.0, 0.08, 0.05)
	inlet.add_child(port)


## The stand's lamp is a spot under the hood pointing at the floor; the wall
## lamp keeps its old omni. No shadows; lights this storey (and layer 1)
## indoors, everything but interiors outdoors (CORE.md light layers).
func _ensure_glow() -> void:
	_glow = get_node_or_null("Glow") as Light3D
	if _glow != null:
		return
	if is_wall_lamp():
		var omni := OmniLight3D.new()
		omni.position = Vector3(0.0, -0.15, 0.4)
		omni.omni_range = 4.5
		omni.light_energy = 2.6
		_glow = omni
	else:
		var spot := SpotLight3D.new()
		spot.position = Vector3(0.0, GLOW_AT, 0.0)
		spot.rotation_degrees.x = -90.0
		spot.spot_range = GLOW_RANGE
		spot.spot_angle = GLOW_ANGLE
		spot.light_energy = GLOW_ENERGY
		_glow = spot
	_glow.name = "Glow"
	_glow.light_color = Color(0.72, 0.95, 0.55)
	_glow.shadow_enabled = false
	add_child(_glow)
	if is_inside_tree():
		_glow.light_cull_mask = BuildingInterior.lamp_mask_at(_glow.global_position, get_tree())


func prompt_text(_player: Node) -> String:
	return "Needs power"


func _ensure_interact() -> void:
	_interact = get_node_or_null("Interactable") as Interactable
	if _interact == null:
		_interact = Interactable.new()
		_interact.name = "Interactable"
		add_child(_interact)
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		var body := get_node_or_null("Shape") as CollisionShape3D
		if body != null and body.shape is BoxShape3D:
			var hull := body.shape as BoxShape3D
			box.size = hull.size + Vector3(0.08, 0.16, 0.08)
			col.position = body.position
		else:
			box.size = Vector3(0.7, 0.36, 0.7)
			col.position.y = 2.7
		col.shape = box
		_interact.add_child(col)
	_interact.display_name = "Grow Light"
	_interact.verb = "Needs Power"
	_interact.prompt_key = ""
	_interact.max_distance = 2.8
	_interact.visual_root_path = ^"../Model"
	_interact.punch_on_interact = false
	_interact.sound_on_interact = &""
	_interact.prompt_provider = prompt_text
	_interact.refresh_visuals()


func _apply_power() -> void:
	if _glow != null:
		_glow.visible = _circuit_live
		_glow.light_energy = (2.6 if is_wall_lamp() else GLOW_ENERGY) if _circuit_live else 0.0
	if _panel != null:
		_panel.material_override = null if _circuit_live else _dark_panel()
	if _interact != null:
		_interact.enabled = not _circuit_live


## The unlit lamp face: same green, no glow. Shared by every stand.
static func _dark_panel() -> StandardMaterial3D:
	if _panel_off == null:
		_panel_off = StandardMaterial3D.new()
		_panel_off.albedo_color = Color(0.2, 0.32, 0.18)
		_panel_off.roughness = 0.6
	return _panel_off


func to_save_state() -> Dictionary:
	return {"model": _model_kind}


func apply_save_state(_data: Variant) -> void:
	pass
