@tool
class_name PropCuller
extends Node

## Distance culling for furniture and clutter. Every mesh under a placed /
## buildable prop, or under a hand-placed furniture, grow-room or clutter
## scene, gets a renderer visibility range sized to that mesh: a mug drops out
## around 40 m, a couch or rack around 80 m. The renderer checks the range per
## camera, so there is no per-frame script cost, culled meshes stop casting
## shadows, and gameplay code that toggles `visible` is untouched.
##
## Meshes a prop adds later (mounted printers, plant stages, stowed food) are
## picked up through [signal SceneTree.node_added]. A copy that ends up on a
## vehicle, player or NPC (van cargo visuals) has the range taken off again.
## Ranges scale with [member GameConfig.view_distance].
##
## Other systems hand their own authored ranges to [method scale_range] (city
## street dressing, interiors, shop signs), so the one View distance setting
## moves every client-side draw range at once, live. @tool only so those tool
## scripts can call it in the editor; the node itself is made at run time.

const GROUP := &"prop_culled"
const META_BASE := &"prop_cull_base"
## Ranges registered through [method scale_range]. Kept apart from [constant
## GROUP] so the prop sweep never takes them off again.
const SCALED_GROUP := &"view_scaled"
const META_SCALED := &"view_range_base"
## Hand-placed scenes from these folders count as props even when their root
## is not in the `placed_prop` group (raw furniture GLBs, barrels, boxes).
const ROOT_SCENE_PREFIXES: Array[String] = [
	"res://scenes/props/",
	"res://scenes/ProductProduce/",
	"res://assets/Furniture/",
	"res://assets/ProduceProducts/",
	"res://assets/Buildings/Physics_Props/",
]
## Doors are part of the building shell; culling one leaves a hole in the wall.
const KEEP_GROUPS: Array[StringName] = [&"swing_door"]

const MIN_RANGE := 35.0
const RANGE_PER_METER := 22.0
const MAX_RANGE := 110.0
## Hysteresis so a mesh on the edge does not flicker while the camera bobs.
const RANGE_MARGIN := 5.0
const LIGHT_RANGE := 45.0
const LIGHT_FADE := 10.0
## [member GameConfig.view_distance] that maps to the ranges above.
const REFERENCE_VIEW_DISTANCE := 220.0
## Small clutter: a mesh whose base range is at most this (a prop up to
## [member City.small_size] across, City's small street dressing). The
## Shadows setting's LOW takes their sun shadow off ([ShadowQuality]).
const SMALL_CLUTTER_RANGE := MIN_RANGE + 1.2 * RANGE_PER_METER

var _world: Node
var _fx_root: Node
var _scale := 1.0
var _pending: Array = []
var _flush_queued := false


func _ready() -> void:
	_world = get_parent()
	if _world is WorldRuntime:
		_fx_root = (_world as WorldRuntime).local_fx
	_scale = view_scale()
	get_tree().node_added.connect(_on_node_added)
	GameConfig.gameplay_settings_changed.connect(_on_settings_changed)
	_sweep(_world)


## Multiplier on every client-side draw range ([method GameConfig.view_scale]).
## 1.0 in the editor, where autoloads do not run.
static func view_scale() -> float:
	if Engine.is_editor_hint():
		return 1.0
	return clampf(GameConfig.view_distance / REFERENCE_VIEW_DISTANCE, 0.5, 3.0)


## Gives [param node] a draw range of [param base] metres at the default view
## distance, scaled by the View distance setting now and whenever it changes:
## a mesh's [member GeometryInstance3D.visibility_range_end], a light's
## [member Light3D.distance_fade_begin]. Render only; nothing else reads it.
static func scale_range(node: Node, base: float) -> void:
	if not Engine.is_editor_hint():
		node.set_meta(META_SCALED, base)
		node.add_to_group(SCALED_GROUP)
	_apply_scaled(node, base * view_scale())
	ShadowQuality.fit_caster(node)


## A mesh small enough to count as clutter: its base draw range (prop or
## [method scale_range]) is within [constant SMALL_CLUTTER_RANGE].
static func is_small_clutter(gi: GeometryInstance3D) -> bool:
	var base := float(gi.get_meta(META_BASE, gi.get_meta(META_SCALED, 0.0)))
	return base > 0.0 and base <= SMALL_CLUTTER_RANGE


static func _apply_scaled(node: Node, reach: float) -> void:
	var gi := node as GeometryInstance3D
	if gi != null:
		gi.visibility_range_end = reach
		return
	var light := node as Light3D
	if light != null:
		light.distance_fade_begin = reach


func _on_settings_changed() -> void:
	var next := view_scale()
	if is_equal_approx(next, _scale):
		return
	_scale = next
	for node: Node in get_tree().get_nodes_in_group(GROUP):
		_apply_range(node, float(node.get_meta(META_BASE, MIN_RANGE)))
	for node: Node in get_tree().get_nodes_in_group(SCALED_GROUP):
		_apply_scaled(node, float(node.get_meta(META_SCALED, 0.0)) * _scale)


func _sweep(from: Node) -> void:
	var stack: Array[Node] = [from]
	var inside: Array[bool] = [false]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		var in_prop: bool = inside.pop_back()
		if node == _fx_root or _keeps_full_range(node):
			continue
		in_prop = in_prop or _is_prop_root(node)
		if in_prop:
			_cull(node)
		for child: Node in node.get_children():
			stack.append(child)
			inside.append(in_prop)


func _on_node_added(node: Node) -> void:
	if not (node is GeometryInstance3D or node is Light3D):
		return
	_pending.append(node)
	if not _flush_queued:
		_flush_queued = true
		_flush.call_deferred()


## Deferred so the prop's own _ready has joined its groups and finished
## building meshes before the size is measured.
func _flush() -> void:
	_flush_queued = false
	var batch := _pending
	_pending = []
	for entry: Variant in batch:
		if not is_instance_valid(entry):
			continue
		var node := entry as Node
		if node == null or not node.is_inside_tree():
			continue
		if _under_prop(node):
			_cull(node)
		elif node.has_meta(META_BASE):
			_uncull(node)


func _under_prop(node: Node) -> bool:
	var found := false
	var n := node
	while n != null:
		if n == _world:
			return found
		if n == _fx_root or _keeps_full_range(n):
			return false
		if not found and _is_prop_root(n):
			found = true
		n = n.get_parent()
	return false


func _is_prop_root(node: Node) -> bool:
	if node.is_in_group(PlacedProp.GROUP):
		return true
	var path := node.scene_file_path
	if path.is_empty():
		return false
	for prefix: String in ROOT_SCENE_PREFIXES:
		if path.begins_with(prefix):
			return true
	return false


func _keeps_full_range(node: Node) -> bool:
	if node is Player or node is Npc or node is Vehicle or node is Projectile:
		return true
	for group: StringName in KEEP_GROUPS:
		if node.is_in_group(group):
			return true
	return false


func _cull(node: Node) -> void:
	var gi := node as GeometryInstance3D
	if gi != null:
		if gi.visibility_range_end > 0.0 and not gi.has_meta(META_BASE):
			return
		var size := (gi.global_transform * gi.get_aabb()).get_longest_axis_size()
		var base := clampf(MIN_RANGE + size * RANGE_PER_METER, MIN_RANGE, MAX_RANGE)
		gi.visibility_range_begin = 0.0
		gi.visibility_range_end_margin = RANGE_MARGIN
		gi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		_track(gi, base)
		return
	var light := node as Light3D
	if light != null:
		if light.distance_fade_enabled and not light.has_meta(META_BASE):
			return
		light.distance_fade_enabled = true
		light.distance_fade_length = LIGHT_FADE
		_track(light, LIGHT_RANGE)


func _track(node: Node, base: float) -> void:
	node.set_meta(META_BASE, base)
	if not node.is_in_group(GROUP):
		node.add_to_group(GROUP)
	_apply_range(node, base)
	ShadowQuality.fit_caster(node)


func _apply_range(node: Node, base: float) -> void:
	var reach := base * _scale
	var gi := node as GeometryInstance3D
	if gi != null:
		gi.visibility_range_end = reach
		return
	var light := node as Light3D
	if light != null:
		light.distance_fade_begin = maxf(reach - LIGHT_FADE, 0.0)


func _uncull(node: Node) -> void:
	node.remove_meta(META_BASE)
	if node.is_in_group(GROUP):
		node.remove_from_group(GROUP)
	var gi := node as GeometryInstance3D
	if gi != null:
		gi.visibility_range_end = 0.0
		if gi.has_meta(ShadowQuality.META_CAST):
			gi.cast_shadow = gi.get_meta(ShadowQuality.META_CAST)
			gi.remove_meta(ShadowQuality.META_CAST)
		return
	var light := node as Light3D
	if light != null:
		light.distance_fade_enabled = false
