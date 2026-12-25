class_name AtmBreachWindow
extends TimingLockWindow

## ATM breach: the lock housing cut open in 3D ([code]atm_lock_rig.gd[/code]),
## one row per round, stacked top to bottom. Each row has a green tumbler of
## the same width and the pick sweeping back and forth across it; stop the
## pick on the green and the tumbler goes white and slides into the bay at the
## left wall, and the next row starts, faster than the last. A miss snaps the
## pick and the run starts over from the top with new zones.

## Green zone width as a share of the bar. Every bar gets the same width.
const ZONE_WIDTH := 0.14
## Sweeps per second (full bar lengths) for each bar, top to bottom. An
## advanced pick plays the first two.
const SPEEDS: Array[float] = [0.42, 0.68, 0.98, 1.32]
const AtmLockRig := preload("res://scripts/ui/atm_lock_rig.gd")

## Per bar: green zone start (0..1) and where the tick stopped (or -1).
var zones: Array[float] = []
var stops: Array[float] = []
## Where the moving tick is (0..1) and which way it goes.
var tick := 0.0
var _dir := 1.0


func _make_rig() -> LockRig:
	return AtmLockRig.new()


func _pose_rig(rig: LockRig) -> void:
	var shake := _flash * 2.0 if _flash_color == UITheme.ERROR else 0.0
	rig.call(&"set_tick", _stage, tick, is_cracked(), shake)
	rig.call(&"set_flash", _flash_color, _flash * 2.6)


func _reset_game() -> void:
	zones.clear()
	stops.clear()
	for i in _stages:
		zones.append(randf_range(0.08, 0.92 - ZONE_WIDTH))
		stops.append(-1.0)
	tick = 0.0
	_dir = 1.0
	if _rig != null:
		_rig.call(&"set_zones", zones, ZONE_WIDTH)
	_say("")


func speed_of(index: int) -> float:
	return SPEEDS[mini(index, SPEEDS.size() - 1)]


func _tick_game(delta: float) -> void:
	if _stage >= _stages:
		return
	tick += _dir * speed_of(_stage) * delta
	if tick >= 1.0:
		tick = 2.0 - tick
		_dir = -1.0
	elif tick <= 0.0:
		tick = -tick
		_dir = 1.0


func _in_zone() -> bool:
	if _stage >= _stages:
		return false
	var start := zones[_stage]
	return tick >= start and tick <= start + ZONE_WIDTH


func _on_hit() -> void:
	stops[_stage - 1] = tick
	_set_tumbler(_stage - 1)
	tick = 0.0
	_dir = 1.0
	_say("")


func _on_cracked() -> void:
	stops[_stage - 1] = tick
	_set_tumbler(_stage - 1)


func _set_tumbler(index: int) -> void:
	if _rig != null:
		_rig.call(&"mark_set", index)


## Every miss snaps a pick (the last one ends the game, see
## [method TimingLockWindow.out_of_picks]).
func _on_miss() -> void:
	_stage = 0
	_reset_game()
	_say("Snapped", UITheme.ERROR)
	_snap_pick()

