class_name TimingLockWindow
extends JuicyWindow

## Base for the press-on-time lockpick games (ATM breach bars, car dial).
## Doors keep the first-person pin game ([code]lockpick_window.gd[/code]).
##
## Talks to its target the same way the pin game does: `lockpick_display_name`,
## `lockpick_in_reach` / `_in_reach`, `cancel_lockpick`, `request_unlock` once
## cracked, `request_break_lockpick` when a pick snaps (every press off the
## green). A basic lockpick plays [constant BASIC_STAGES] rounds, an advanced
## one [constant ADVANCED_STAGES]. When the last pick snaps the game stops on
## [constant LockDock.OUT_OF_PICKS] and closes ([method out_of_picks]).
##
## Space or LMB stops the tick ([method press]). Subclasses build the 3D lock
## ([method _make_rig], a [LockRig] mounted on the player camera, so it only
## exists while the window is open), pose it each frame ([method _pose_rig])
## and say whether a press landed. Under the lock hangs the [LockDock]: rounds
## set and one status word; the keycaps sit low at the bottom.

const BASIC_STAGES := 4
const ADVANCED_STAGES := 2
const REACH := 7.2
## Seconds the OPEN card stays up before the lock gives.
const SUCCESS_HOLD := 0.5

var _target: Node
var _stages := BASIC_STAGES
var _stage := 0
var _done := false
var _closing := false
var _cracked: Node
var _success_left := 0.0
var _reach_grace := 0.0
var _flash := 0.0
var _flash_color := Color.WHITE
## The last pick snapped: the game is frozen until [member _out_left] runs out.
var _out := false
var _out_left := 0.0

var _body: Control
var _rig: LockRig
var _dock: LockDock


## The lock games keep the pad cursor ([PadNav] stays off).
func pad_cursor() -> bool:
	return true


func _on_ready_configured() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	set_process(false)


func bind_target(node: Node) -> void:
	_target = node


func bind_vehicle(node: Node) -> void:
	bind_target(node)


## Rounds this pick plays.
func stages() -> int:
	return _stages


func stage() -> int:
	return _stage


func is_cracked() -> bool:
	return _done


## True once the last pick snapped (the game closes shortly).
func is_out() -> bool:
	return _out


## The server says the last pick snapped: freeze on "Out of lockpicks", then
## close after [constant LockDock.OUT_HOLD].
func out_of_picks() -> void:
	if not is_open or _done or _out:
		return
	_out = true
	_out_left = LockDock.OUT_HOLD
	_dock.set_status(LockDock.OUT_OF_PICKS, UITheme.ERROR)


# --------------------------------------------------------------------------
# Layer
# --------------------------------------------------------------------------

## No card: a light shade, the 3D lock on the camera, and the dock over it.
func _build() -> void:
	var shade := ColorRect.new()
	shade.name = "Backdrop"
	shade.color = Color(0, 0, 0, 0.08)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	move_child(shade, 0)
	_backdrop = shade
	_body = Control.new()
	_body.name = "Body"
	_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_body)
	_panel = _body
	_dock = LockDock.new()
	_dock.name = "LockDock"
	_body.add_child(_dock)
	_dock.set_keys([["SPACE", _action_word()], ["ESC", "Leave"]])


func _pop_target() -> Control:
	return _panel


# --------------------------------------------------------------------------
# Open / close
# --------------------------------------------------------------------------

func _on_before_open() -> void:
	_done = false
	_closing = false
	_cracked = null
	_stage = 0
	_success_left = 0.0
	_flash = 0.0
	_out = false
	_out_left = 0.0
	_stages = ADVANCED_STAGES if _holding_advanced() else BASIC_STAGES
	_dock.reset()
	_enter_view()
	_reset_game()
	_refresh_copy()
	_pose()
	_reach_grace = 0.45
	set_process(true)


func _on_before_close() -> void:
	_exit_view()
	if _cracked == null and _target != null and is_instance_valid(_target) \
			and _target.has_method("cancel_lockpick"):
		_target.call("cancel_lockpick")
	_target = null
	_done = false
	set_process(false)


func _on_after_close() -> void:
	_drop_rig()
	var lock := _cracked
	_cracked = null
	if lock != null and is_instance_valid(lock) and lock.has_method("request_unlock"):
		lock.call("request_unlock", UIManager.local_player)


## Crouch into the lock (hand and phone away) and mount the 3D lock.
func _enter_view() -> void:
	_drop_rig()
	var player := UIManager.local_player as Player
	if player == null:
		return
	player.enter_lockpick_view()
	if player.camera == null:
		return
	_rig = _make_rig()
	if _rig == null:
		return
	_rig.name = "LockRig"
	_rig.mount_on(player.camera)
	_rig.watch_stock(player.inventory)


func _exit_view() -> void:
	var player := UIManager.local_player as Player
	if player != null:
		player.exit_lockpick_view()


func _drop_rig() -> void:
	if _rig != null and is_instance_valid(_rig):
		_rig.dismount()
		_rig.queue_free()
	_rig = null


func _process(delta: float) -> void:
	if not is_open:
		return
	_flash = maxf(0.0, _flash - delta)
	if _reach_grace > 0.0:
		_reach_grace = maxf(0.0, _reach_grace - delta)
	elif not _still_in_reach():
		UIManager.toast(_too_far_text(), UIManager.ToastKind.WARN, 1.6)
		close()
		return
	if _out:
		_out_left -= delta
		_pose()
		if _out_left <= 0.0 and not _closing:
			_closing = true
			close()
		return
	if _done:
		_success_left -= delta
		_pose()
		if _success_left <= 0.0 and not _closing:
			_closing = true
			Sfx.play_ui(&"craft_done", -8.0)
			close()
		return
	_tick_game(delta)
	_pose()


func _pose() -> void:
	if _rig == null or not is_instance_valid(_rig):
		return
	_pose_rig(_rig)
	_dock.follow(_rig)


func _input(event: InputEvent) -> void:
	if not is_open or _done or _out:
		return
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_SPACE:
		press()
		get_viewport().set_input_as_handled()
		return
	var mouse := event as InputEventMouseButton
	if mouse != null and mouse.pressed and mouse.button_index == MOUSE_BUTTON_LEFT:
		press()
		get_viewport().set_input_as_handled()


## Stop the tick now: a hit moves to the next round, a miss is the
## subclass's to punish.
func press() -> void:
	if not is_open or _done or _out:
		return
	if _in_zone():
		_stage += 1
		Sfx.play_ui(&"ui_click", -8.0, 1.0 + float(_stage) * 0.08)
		_flash_color = UITheme.GOOD
		_flash = 0.3
		if _stage >= _stages:
			_done = true
			_cracked = _target
			_success_left = SUCCESS_HOLD
			_dock.set_status("")
			_dock.set_count_text("OPEN", UITheme.GOOD)
			_on_cracked()
			return
		_on_hit()
	else:
		Sfx.play_ui(&"ui_error", -8.0, 0.85)
		_flash_color = UITheme.ERROR
		_flash = 0.45
		_on_miss()
	_refresh_copy()


## The pick snapped on the server (and for this player's inventory).
func _snap_pick() -> void:
	if _target != null and is_instance_valid(_target) \
			and _target.has_method("request_break_lockpick"):
		_target.call("request_break_lockpick", UIManager.local_player)


func _refresh_copy() -> void:
	if _done:
		return
	_dock.set_count(_stage, _stages)


# --------------------------------------------------------------------------
# Subclass hooks
# --------------------------------------------------------------------------

## The 3D lock for this game (mounted on the camera while open).
func _make_rig() -> LockRig:
	return null


## Pose the lock from the game state; runs every frame while open.
func _pose_rig(_rig_node: LockRig) -> void:
	pass


## The word on the press keycap.
func _action_word() -> String:
	return "Stop"


## Toast when the player walks off mid-game.
func _too_far_text() -> String:
	return "Too far from the lock."


## One short word under the counter ("" clears it).
func _say(text: String, color: Color = UITheme.TEXT) -> void:
	_dock.set_status(text, color)


func _reset_game() -> void:
	pass


func _tick_game(_delta: float) -> void:
	pass


func _in_zone() -> bool:
	return false


func _on_hit() -> void:
	pass


func _on_miss() -> void:
	pass


func _on_cracked() -> void:
	pass


# --------------------------------------------------------------------------
# Target
# --------------------------------------------------------------------------

func _holding_advanced() -> bool:
	var player := UIManager.local_player as Player
	var pick := ItemDB.held_lockpick(player)
	if pick == null:
		pick = ItemDB.best_lockpick(player)
	return pick != null and pick.lockpick_tier >= 2


func _still_in_reach() -> bool:
	if _target == null or not is_instance_valid(_target):
		return false
	var player := UIManager.local_player as Player
	if player == null:
		return false
	if _target.has_method("lockpick_in_reach"):
		return bool(_target.call("lockpick_in_reach", player))
	if _target.has_method("_in_reach"):
		return bool(_target.call("_in_reach", player))
	return player.global_position.distance_to((_target as Node3D).global_position) <= REACH
