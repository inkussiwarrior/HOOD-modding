class_name CarLockpickWindow
extends TimingLockWindow

## Car lock: a 3D steel wheel ([code]car_lock_rig.gd[/code]) spins under a
## fixed needle at the top. Its groove carries one green zone per round,
## each a different width; stop the wheel with a zone under the needle to set
## it (the zone goes white and sinks). Every set zone flips the spin and
## speeds it up a little. A press off the green snaps a pick and is a strike
## (a red lamp under the wheel); after [constant MAX_STRIKES] the attempt is
## over and the car's alarm goes off.

const MAX_STRIKES := 3
## Zone widths in degrees, widest first; shuffled onto the ring each try.
const WIDTHS_BASIC: Array[float] = [40.0, 30.0, 22.0, 15.0]
const WIDTHS_ADVANCED: Array[float] = [38.0, 24.0]
const START_SPEED := 1.7
const SPEED_STEP := 1.16
## The needle points straight down at the ring from the top (screen angle).
const NEEDLE := -PI * 0.5
const CarLockRig := preload("res://scripts/ui/car_lock_rig.gd")

## Per zone: centre angle on the ring (radians, ring space), width (radians), set.
var zone_centres: Array[float] = []
var zone_widths: Array[float] = []
var zone_set: Array[bool] = []
var spin := 0.0
var strikes := 0
var _speed := START_SPEED
var _dir := 1.0
var _failed := false


func _make_rig() -> LockRig:
	return CarLockRig.new()


func _pose_rig(rig: LockRig) -> void:
	var shake := _flash * 2.0 if _flash_color == UITheme.ERROR else 0.0
	rig.call(&"set_spin", spin, shake)
	rig.call(&"set_flash", _flash_color, _flash * 2.6)


func _reset_game() -> void:
	strikes = 0
	_failed = false
	spin = randf() * TAU
	_speed = START_SPEED
	_dir = 1.0 if randf() < 0.5 else -1.0
	zone_centres.clear()
	zone_widths.clear()
	zone_set.clear()
	var widths: Array[float] = (WIDTHS_ADVANCED if _stages <= 2 else WIDTHS_BASIC).duplicate()
	widths.shuffle()
	# Spread the zones round the ring with a random gap between them.
	var slot := TAU / float(widths.size())
	var offset := randf() * TAU
	for i in widths.size():
		var w := deg_to_rad(widths[i])
		var slack := maxf(0.0, slot - w - deg_to_rad(18.0))
		zone_centres.append(offset + slot * i + randf_range(-slack, slack) * 0.5)
		zone_widths.append(w)
		zone_set.append(false)
	if _rig != null:
		_rig.call(&"set_zones", zone_centres, zone_widths)
		_rig.call(&"set_strikes", 0)
	_say("")


func _tick_game(delta: float) -> void:
	if _failed:
		return
	spin = wrapf(spin + _dir * _speed * delta, 0.0, TAU)


## The unset zone under the needle, or -1.
func zone_under_needle() -> int:
	for i in zone_centres.size():
		if zone_set[i]:
			continue
		var at := zone_centres[i] + spin
		if absf(angle_difference(at, NEEDLE)) <= zone_widths[i] * 0.5:
			return i
	return -1


## Turn the ring so zone [param index] sits under the needle (tests).
func align_zone(index: int) -> void:
	spin = wrapf(NEEDLE - zone_centres[index], 0.0, TAU)


func _in_zone() -> bool:
	if _failed:
		return false
	var i := zone_under_needle()
	if i < 0:
		return false
	zone_set[i] = true
	if _rig != null:
		_rig.call(&"mark_set", i)
	return true


func _on_hit() -> void:
	_dir = -_dir
	_speed *= SPEED_STEP
	_say("")


func _on_miss() -> void:
	strikes += 1
	if _rig != null:
		_rig.call(&"set_strikes", strikes)
	_failed = strikes >= MAX_STRIKES
	var car := _target
	_say("Snapped", UITheme.ERROR)
	_snap_pick()
	if not _failed:
		return
	if car != null and is_instance_valid(car) and car.has_method("request_alarm"):
		car.call("request_alarm", UIManager.local_player)
	UIManager.toast("The car alarm went off!", UIManager.ToastKind.ERROR, 2.6)
	_close_soon()


func _close_soon() -> void:
	# Closed and opened again inside the wait (Esc, then a new attempt): every
	# close bumps the serial, and the new attempt is not this one's to close.
	var serial := _close_serial
	await get_tree().create_timer(0.7).timeout
	if is_open and serial == _close_serial:
		close()

