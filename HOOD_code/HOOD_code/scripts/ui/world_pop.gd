class_name WorldPop
extends RefCounted

## Billboard "+N [icon]" that pops up from a point in the world, floats up
## and fades. Local only: the caller makes sure every peer that should see it
## calls it (restocked shelves, ...).

const RISE := 0.55
const LIFE := 1.25
const TEXT_PX := 0.003


static func item_gain(parent: Node, at: Vector3, count: int, item: StringName) -> Node3D:
	if parent == null or not parent.is_inside_tree():
		return null
	var root := Node3D.new()
	root.name = "WorldPop"
	parent.add_child(root)
	root.global_position = at
	var label := Label3D.new()
	label.text = "+%d" % count
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.render_priority = 2
	label.outline_render_priority = 1
	label.pixel_size = TEXT_PX
	label.font_size = 44
	label.outline_size = 12
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.modulate = Color(0.55, 0.96, 0.6)
	label.outline_modulate = Color(0.03, 0.07, 0.04, 0.95)
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	UITheme.apply_label3d(label, true)
	label.offset = Vector2(-6.0, 0.0)
	root.add_child(label)
	var tex := ItemDB.icon(item)
	if tex != null:
		var icon := Sprite3D.new()
		icon.texture = tex
		icon.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		icon.no_depth_test = true
		icon.render_priority = 2
		icon.shaded = false
		icon.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		icon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# Same on-screen height as the digits, whatever the icon's resolution.
		icon.pixel_size = 0.14 / maxf(float(tex.get_height()), 1.0)
		icon.centered = true
		icon.offset = Vector2(float(tex.get_width()) * 0.5 + 0.01 / icon.pixel_size, 0.0)
		root.add_child(icon)
	root.scale = Vector3.ONE * 0.4
	var tween := root.create_tween()
	tween.set_parallel(true)
	tween.tween_property(root, ^"global_position:y", at.y + RISE, LIFE)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(root, ^"scale", Vector3.ONE * 1.12, 0.18)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(root, ^"scale", Vector3.ONE * 0.85, 0.4)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN).set_delay(LIFE - 0.4)
	for node: Node in root.get_children():
		tween.tween_property(node, ^"modulate:a", 0.0, 0.35).set_delay(LIFE - 0.35)
	tween.tween_property(label, ^"outline_modulate:a", 0.0, 0.35).set_delay(LIFE - 0.35)
	tween.chain().tween_callback(root.queue_free)
	return root
