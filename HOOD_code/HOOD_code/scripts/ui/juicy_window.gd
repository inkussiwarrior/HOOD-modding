class_name JuicyWindow
extends Control

## Base class for every in-game window. Handles the pop open / pop close
## animation, mouse capture hand-off and registration with UIManager.
##
## Expected layout: this node is full-rect, with a child named "Panel" holding
## the actual window content. The Panel is what pops.

signal opened
signal closed
signal open_state_changed(open: bool)

## These keep their pre-redesign look ([UIThemeLegacy]).
const LEGACY_WINDOWS: Array[StringName] = [&"phone", &"main_menu", &"menu_language"]
## These keep the charcoal look from before the monochrome rework ([UIThemeClassic]).
const CLASSIC_WINDOWS: Array[StringName] = [&"dialogue"]

@export var window_id: StringName = &""
## Pauses gameplay while this window is open (main menu, pause menu).
@export var pauses_game: bool = false
## Escape and the window's own hotkey will close it.
@export var closable: bool = true
## Only one "exclusive" window can be open at a time.
@export var exclusive: bool = true
## When false the window can sit on the stack without capturing the mouse or
## blocking WASD. Tips use this so the world keeps running.
@export var blocks_gameplay: bool = true
## While open (and blocking), WASD still walks and drives. The phone uses it:
## the mouse is free to tap the screen but the player keeps moving.
@export var allows_movement: bool = false
## Node that plays the pop animation. Defaults to a child named "Panel".
@export var panel_path: NodePath = ^"Panel"
## Opaque window card behind the panel. Turn off when the window draws its
## own chrome or the world should show through (main menu, map, dialogue).
@export var dither_background: bool = true
## Rest pose after pop-in. Leave at 0 unless a window wants a parked tilt.
@export var panel_rest_rotation: float = 0.0

var is_open: bool = false
var _panel: Control
var _backdrop: Control
## Bumped by every [method close]; a fold-away outrun by a newer close or a
## reopen leaves the window alone.
var _close_serial := 0

## Far off any control: a mouse move pushed here leaves every hover.
const TOOLTIP_AWAY := Vector2(-100000.0, -100000.0)


func _ready() -> void:
	_panel = get_node_or_null(panel_path) as Control
	if _panel == null:
		_panel = self
	_backdrop = get_node_or_null(^"Backdrop") as Control
	visible = false
	process_mode = Node.PROCESS_MODE_ALWAYS
	visibility_changed.connect(_on_visibility_drop_tooltips)
	if window_id == &"":
		window_id = StringName(name.to_snake_case())
	UIManager.register_window(self)
	if uses_legacy_style():
		set_meta(UITheme.LEGACY_META, true)
		theme = UIThemeLegacy.get_theme()
		UIThemeLegacy.apply_tree(self)
		if dither_background:
			UIThemeLegacy.apply_dither_background(_panel)
	elif CLASSIC_WINDOWS.has(window_id):
		set_meta(UITheme.CLASSIC_META, true)
		theme = UIThemeClassic.get_theme()
		UIThemeClassic.apply_tree(self)
		UIThemeClassic.style_window_tree(self, _panel, dither_background)
	else:
		UITheme.apply_tree(self)
		UITheme.style_window_tree(self, _panel, dither_background)
	_on_ready_configured()


func uses_legacy_style() -> bool:
	return LEGACY_WINDOWS.has(window_id)


## Game-window cards unfold vertically like the HUD objective card. Windows
## that pop a custom target (inventory sheet, phone, lockpick) or keep the
## legacy / classic look keep the old pop.
func unfolds() -> bool:
	return dither_background and _panel != self and _pop_target() == _panel \
		and not uses_legacy_style() and not CLASSIC_WINDOWS.has(window_id)


func play_open_animation() -> void:
	if unfolds():
		Juicy.unfold_in(_panel)
	else:
		Juicy.pop_in(_pop_target(), panel_rest_rotation)


## Override in subclasses instead of _ready() so registration always happens.
func _on_ready_configured() -> void:
	pass


## Override to refresh contents right before the window appears.
func _on_before_open() -> void:
	pass


## Override for cleanup right before the window disappears.
func _on_before_close() -> void:
	pass


## Node that plays pop-in / pop-out. Defaults to the panel.
func _pop_target() -> Control:
	return _panel


func open() -> void:
	if is_open:
		return
	is_open = true
	open_state_changed.emit(true)
	_on_before_open()
	visible = true
	if _backdrop != null:
		_backdrop.modulate.a = 0.0
		create_tween().tween_property(_backdrop, ^"modulate:a", 1.0, 0.15)
	play_open_animation()
	Sfx.play_ui(&"ui_open", -12.0)
	opened.emit()
	UIManager.notify_window_opened(self)


func close() -> void:
	if not is_open:
		return
	is_open = false
	open_state_changed.emit(false)
	if get_viewport() != null:
		get_viewport().gui_release_focus()
	drop_tooltips(self)
	_on_before_close()
	if _backdrop != null:
		create_tween().tween_property(_backdrop, ^"modulate:a", 0.0, 0.12)
	var target := _pop_target()
	var tween := Juicy.unfold_out(target) if unfolds() else Juicy.pop_out(target, false)
	Sfx.play_ui(&"ui_close", -14.0)
	_close_serial += 1
	var serial := _close_serial
	# Not `await tween.finished`: a tween killed early (another Juicy call on
	# the same node) never emits it, and the window stayed on the stack for
	# good, holding the cursor and blocking the phone key.
	while tween != null and tween.is_valid() and tween.is_running() and is_inside_tree():
		await get_tree().process_frame
	# Reopened (or closed again) while it folded away: that call owns it now.
	if is_open or serial != _close_serial or not is_inside_tree():
		return
	_finish_close(target)


## Hide and drop from the window stack on this frame. Used when a session
## starts so the cursor can capture without waiting on the pop-out tween.
func close_immediate() -> void:
	if not is_open:
		visible = false
		UIManager.notify_window_closed(self)
		return
	is_open = false
	open_state_changed.emit(false)
	if get_viewport() != null:
		get_viewport().gui_release_focus()
	drop_tooltips(self)
	_on_before_close()
	Juicy.reset(_pop_target())
	_finish_close(_pop_target())


func _finish_close(target: Control) -> void:
	visible = false
	target.scale = Vector2.ONE
	target.rotation = panel_rest_rotation
	target.modulate.a = 1.0
	_on_after_close()
	closed.emit()
	UIManager.notify_window_closed(self)


## Override for cleanup after the pop-out finishes and the window is hidden.
func _on_after_close() -> void:
	pass


## Takes down every tooltip [param root] shows, the moment it closes or
## hides: the engine's ("Close" on the X) and the item card.
## Godot drops a tooltip when its control hides, but not inside a
## [SubViewport] (the character sheet, phone, ATM, dialogue and title
## sheets), whose controls never see the window go, and not while a
## window folds away. Those get a mouse move far off every control.
static func drop_tooltips(root: Node) -> void:
	if root == null or not root.is_inside_tree():
		return
	var vp := root.get_viewport()
	var hovered := vp.gui_get_hovered_control() if vp != null else null
	if hovered != null and (hovered == root or root.is_ancestor_of(hovered)):
		_hide_tip_popups(hovered, root)
	for node: Node in root.find_children("*", "SubViewport", true, false):
		var sub := node as SubViewport
		if sub.gui_get_hovered_control() == null:
			continue
		var away := InputEventMouseMotion.new()
		away.position = TOOLTIP_AWAY
		away.global_position = TOOLTIP_AWAY
		sub.push_input(away, true)
	if UIManager != null:
		UIManager.hide_item_tip()


## The engine parents its tooltip popup to the control the text came from:
## the hovered one or a parent of it, up to [param root].
static func _hide_tip_popups(from: Control, root: Node) -> void:
	var at: Node = from
	while at != null:
		for child: Node in at.get_children(true):
			var popup := child as PopupPanel
			if popup != null and popup.visible:
				popup.hide()
		if at == root:
			break
		at = at.get_parent()


func _on_visibility_drop_tooltips() -> void:
	if not is_visible_in_tree():
		drop_tooltips(self)


func toggle() -> void:
	if is_open:
		close()
	else:
		open()


# --------------------------------------------------------------------------
# Controller ([PadNav]). Override what a window needs.
# --------------------------------------------------------------------------

## True when the pad should drive a free cursor here instead of moving focus
## (the cursor aims: lock games, the map).
func pad_cursor() -> bool:
	return false


## Controls whose targets the pad walks (a modal card alone while it is up;
## the content of a sheet [SubViewport]).
func pad_nav_roots() -> Array:
	return [self]


## Where [param view] (a [SubViewport] holding some of [method pad_nav_roots])
## shows on screen, in window pixels, so focus moves between it and the rest
## the right way. Empty: its own pixels.
func pad_view_rect(_view: Viewport) -> Rect2:
	return Rect2()


## The control focus starts on when the window opens (null: the first in
## reading order, BACK and the close X last).
func pad_first() -> Control:
	return null


## A on [param control] (null: nothing focused). True when the window handled
## it; false clicks it.
func pad_press(_control: Control, _key: int) -> bool:
	return false


## LB / RB ([param dir] -1 / 1). True when the window switched a tab.
func pad_tab(_dir: int) -> bool:
	return false


## Any pad button or stick event before focus navigation sees it. True eats it.
func pad_input(_event: InputEvent) -> bool:
	return false


## True while this window freezes the world ([method UIManager.refresh_pause]).
## [member pauses_game] unless a window decides per session (the pause menu).
func wants_pause() -> bool:
	return pauses_game


## Window pixels of [param control]'s rect (its canvas through the root
## viewport), for [method pad_view_rect].
static func screen_rect(control: Control) -> Rect2:
	var xf := control.get_viewport().get_final_transform() * control.get_global_transform_with_canvas()
	return Rect2(xf.origin, control.size * xf.get_scale())
