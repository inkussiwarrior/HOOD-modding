@tool
class_name ShadowQuality
extends RefCounted

## Shadows setting (Settings > VIDEO > Shadows): how the world's Sun casts.
## Client render only, nothing is replicated, so every peer picks its own.
##
## [method apply] sets the world's root `Sun` (every `*_world.tscn` has one),
## the engine's directional shadow atlas and the small-clutter casters. The
## world calls it when it loads and when the session starts, and again on
## [signal GameConfig.shadow_settings_changed], so a change shows at once.
##
## LOW also stops small clutter casting the sun shadow: the meshes
## [PropCuller] ranges as small ([method PropCuller.is_small_clutter]). The
## meshes it ranges later go through [method fit_caster].

const OFF := 0
const LOW := 1
const MEDIUM := 2
const HIGH := 3
const NAMES: Array[String] = ["OFF", "LOW", "MEDIUM", "HIGH"]
## HIGH: the look the Sun was authored with.
const DEFAULT := HIGH

## Per preset: sun shadow range (m), split mode and atlas side (px; OFF keeps
## a small one so the unused atlas frees its memory). A missing key keeps the
## authored value: HIGH is the Sun's own scene values (45 m, 2 splits) and
## the project's atlas, exactly as shipped.
const PRESETS: Array[Dictionary] = [
	{"atlas": 256},
	{"range": 25.0, "mode": DirectionalLight3D.SHADOW_ORTHOGONAL, "atlas": 1024},
	{"range": 35.0, "mode": DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, "atlas": 2048},
	{},
]
## The Sun's authored [range, mode], kept the first time a preset applies.
const META_AUTHORED := &"shadow_quality_authored"
const ATLAS_SETTING := "rendering/lights_and_shadows/directional_shadow/size"
const ATLAS_16_BITS := "rendering/lights_and_shadows/directional_shadow/16_bits"
## Original [member GeometryInstance3D.cast_shadow] of a clutter mesh LOW
## turned off.
const META_CAST := &"shadow_quality_cast"


static func sanitize(level: int) -> int:
	return clampi(level, OFF, HIGH)


## [param text] is a preset name (any case) or its index; anything else is
## [constant DEFAULT].
static func parse(text: String) -> int:
	var index := NAMES.find(text.strip_edges().to_upper())
	if index >= 0:
		return index
	return sanitize(text.to_int()) if text.is_valid_int() else DEFAULT


## Small clutter casts the sun shadow at [param level].
static func small_casts(level: int) -> bool:
	return level != LOW


## Applies [member GameConfig.shadows] to [param world]'s Sun, the atlas and
## every small clutter mesh in the tree.
static func apply(world: Node) -> void:
	if Engine.is_editor_hint() or world == null or not world.is_inside_tree():
		return
	var level := GameConfig.shadows
	apply_sun(world.get_node_or_null(^"Sun") as DirectionalLight3D, level)
	var tree := world.get_tree()
	for group: StringName in [PropCuller.GROUP, PropCuller.SCALED_GROUP]:
		for node: Node in tree.get_nodes_in_group(group):
			_fit(node as GeometryInstance3D, level)


static func apply_sun(sun: DirectionalLight3D, level: int) -> void:
	level = sanitize(level)
	var preset := PRESETS[level]
	RenderingServer.directional_shadow_atlas_set_size(
		int(preset.get("atlas", ProjectSettings.get_setting(ATLAS_SETTING, 4096))),
		bool(ProjectSettings.get_setting(ATLAS_16_BITS, true)))
	if sun == null:
		return
	if not sun.has_meta(META_AUTHORED):
		sun.set_meta(META_AUTHORED, [sun.directional_shadow_max_distance, sun.directional_shadow_mode])
	var authored: Array = sun.get_meta(META_AUTHORED)
	sun.shadow_enabled = level != OFF
	sun.directional_shadow_max_distance = float(preset.get("range", authored[0]))
	sun.directional_shadow_mode = preset.get("mode", authored[1])


## A mesh [PropCuller] just ranged: casts or not per the current preset.
static func fit_caster(node: Node) -> void:
	if Engine.is_editor_hint():
		return
	_fit(node as GeometryInstance3D, GameConfig.shadows)


static func _fit(gi: GeometryInstance3D, level: int) -> void:
	if gi == null:
		return
	if small_casts(level):
		if gi.has_meta(META_CAST):
			gi.cast_shadow = gi.get_meta(META_CAST) as GeometryInstance3D.ShadowCastingSetting
			gi.remove_meta(META_CAST)
		return
	if gi.has_meta(META_CAST) or not PropCuller.is_small_clutter(gi):
		return
	match gi.cast_shadow:
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			return
	gi.set_meta(META_CAST, gi.cast_shadow)
	gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
