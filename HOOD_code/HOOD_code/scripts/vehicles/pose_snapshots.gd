class_name PoseSnapshots
extends RefCounted

## Snapshot interpolation for a pose another peer streams (a car someone else
## drives). Each snapshot carries the sender's own clock, so late or bunched
## packets do not bend the path. Playback runs [member delay] seconds behind
## the sender (its send interval plus the arrival jitter of the last couple of
## seconds), interpolates position (a smooth cubic, see [method _hermite]) and
## rotation (slerp) between the two snapshots around that time, extrapolates a
## short way when the buffer runs dry, and eases any correction out instead of
## snapping. Only a jump past [constant TELEPORT_DISTANCE] snaps. Pure data:
## the owner pushes on receipt and samples once per rendered frame.

## Playout delay bounds (seconds).
const MIN_DELAY := 0.08
const MAX_DELAY := 0.25
## Margin on top of the send interval plus jitter (seconds).
const DELAY_MARGIN := 0.02
## Arrival lags kept for the clock offset and the jitter (~2 s at 20 Hz).
const LAG_WINDOW := 40
## While it drifts onto a new delay, playback runs at most this much faster or
## slower, closing this fraction of the gap per second. The rate itself
## changes by at most RATE_SLEW per second, so the car never steps in speed.
const MAX_TIME_WARP := 0.1
const TIME_WARP_GAIN := 2.0
const RATE_SLEW := 0.5
## Further off than this (seconds), the playback clock jumps instead.
const MAX_CLOCK_ERROR := 0.5
## Past the newest snapshot it carries on along the last step at full speed
## for EXTRAPOLATE_FULL seconds, eases to a stop by EXTRAPOLATE_STOP, then holds.
## Cars rarely change speed much in a fifth of a second, so a short dry spell
## is guessed at full speed and needs only a small correction.
const EXTRAPOLATE_FULL := 0.2
const EXTRAPOLATE_STOP := 0.35
## Time step used to read the path's velocity when a correction starts.
const VELOCITY_PROBE := 0.008
## Corrections (end of an extrapolation, a restarted stream) fade out: the
## offset on a critically damped spring of this stiffness (1/s), so it eases
## off instead of starting at full speed; the turn exponentially.
const BLEND_RATE := 12.0
const TURN_BLEND_RATE := 8.0
## A jump this far (metres) between snapshots, or in a correction, snaps.
const TELEPORT_DISTANCE := 8.0
## A gap this long in the sender's clock (seconds) starts the stream over.
const RESET_GAP := 1.0
const MAX_SNAPSHOTS := 32

## Current playout delay (seconds).
var delay := 0.1
## True while the last sample ran past the newest snapshot.
var extrapolating := false

var _times := PackedFloat64Array()
var _origins := PackedVector3Array()
var _rotations: Array[Quaternion] = []
var _lags := PackedFloat64Array()
var _lag_next := 0
## Local arrival time minus sender time, lowest in the window.
var _offset := 0.0
var _interval := 0.05
## Playback time on the sender's clock, and how fast it runs.
var _play := 0.0
var _rate := 1.0
var _playing := false
var _corr_origin := Vector3.ZERO
var _corr_velocity := Vector3.ZERO
var _corr_rotation := Quaternion.IDENTITY
var _shown := Transform3D.IDENTITY
var _has_shown := false
var _blend_pending := false


func clear() -> void:
	_drop_poses()
	_lags.clear()
	_lag_next = 0
	_interval = 0.05
	delay = 0.1
	_playing = false
	_has_shown = false


func is_empty() -> bool:
	return _times.is_empty()


func size() -> int:
	return _times.size()


## Where playback is, on the sender's clock (seconds).
func playback_time() -> float:
	return _play


## The newest pose received: the sender's latest truth.
func newest() -> Transform3D:
	var last := _times.size() - 1
	if last < 0:
		return _shown
	return Transform3D(Basis(_rotations[last]), _origins[last])


## The next sample fades in from [param xform] (the pose on screen now)
## instead of jumping to the buffered one.
func start_from(xform: Transform3D) -> void:
	_shown = xform
	_has_shown = true
	_blend_pending = true


## Adds the pose the sender had at [param sent] (its clock, seconds), received
## at [param now] (this peer's clock, seconds). Repeats and reordered packets
## are ignored.
func push(sent: float, xform: Transform3D, now: float) -> void:
	var count := _times.size()
	if count > 0:
		var last := _times[count - 1]
		if sent <= last:
			if sent > last - RESET_GAP:
				return
			_restart()
		elif sent - last > RESET_GAP:
			_restart()
		elif xform.origin.distance_to(_origins[count - 1]) > TELEPORT_DISTANCE:
			_drop_poses()
		count = _times.size()
	if count > 0:
		_interval = lerpf(_interval, clampf(sent - _times[count - 1], 0.008, 0.5), 0.1)
	_note_lag(now - sent)
	# Past the newest snapshot the shown pose was a guess; keep the screen
	# where it is, moving as it was, and ease the difference out.
	var mend := _playing and count > 0 and _play > _times[count - 1]
	var guess := Transform3D.IDENTITY
	var guess_velocity := Vector3.ZERO
	if mend:
		guess = _raw_at(_play)
		guess_velocity = (guess.origin - _raw_at(_play - VELOCITY_PROBE).origin) / VELOCITY_PROBE
	_times.append(sent)
	_origins.append(xform.origin)
	_rotations.append(xform.basis.get_rotation_quaternion())
	if mend:
		var found := _raw_at(_play)
		if _carry_correction(guess, found):
			_corr_velocity += guess_velocity \
				- (found.origin - _raw_at(_play - VELOCITY_PROBE).origin) / VELOCITY_PROBE
	if _times.size() > MAX_SNAPSHOTS:
		_remove_first()


## The pose to show this frame. [param now] is this peer's clock (seconds),
## [param delta] the frame time.
func sample(now: float, delta: float) -> Transform3D:
	if _times.is_empty():
		return _shown
	var target := now - _offset - delay
	if not _playing:
		_playing = true
		_play = target
		_rate = 1.0
	else:
		var error := target - (_play + delta)
		if absf(error) > MAX_CLOCK_ERROR:
			_play = target
			_rate = 1.0
		else:
			var want := 1.0 + clampf(error * TIME_WARP_GAIN, -MAX_TIME_WARP, MAX_TIME_WARP)
			_rate = move_toward(_rate, want, RATE_SLEW * delta)
			_play += delta * _rate
	var raw := _raw_at(_play)
	extrapolating = _play > _times[_times.size() - 1]
	if _blend_pending:
		_blend_pending = false
		_corr_origin = Vector3.ZERO
		_corr_velocity = Vector3.ZERO
		_corr_rotation = Quaternion.IDENTITY
		if _has_shown:
			_carry_correction(_shown, raw)
	else:
		var decay := exp(-BLEND_RATE * delta)
		var spring := (_corr_velocity + _corr_origin * BLEND_RATE) * delta
		_corr_origin = (_corr_origin + spring) * decay
		_corr_velocity = (_corr_velocity - spring * BLEND_RATE) * decay
		_corr_rotation = Quaternion.IDENTITY.slerp(_corr_rotation, exp(-TURN_BLEND_RATE * delta))
	_trim()
	_shown = Transform3D(Basis((_corr_rotation * raw.basis.get_rotation_quaternion()).normalized()),
		raw.origin + _corr_origin)
	_has_shown = true
	return _shown


func _raw_at(t: float) -> Transform3D:
	var count := _times.size()
	if count == 1 or t <= _times[0]:
		return Transform3D(Basis(_rotations[0]), _origins[0])
	var i := 0
	while i < count - 1 and _times[i + 1] <= t:
		i += 1
	if i < count - 1:
		var span := _times[i + 1] - _times[i]
		var w := (t - _times[i]) / span
		return Transform3D(Basis(_rotations[i].slerp(_rotations[i + 1], w)), _hermite(i, w, span))
	# Ran dry: carry on along the last step, ease to a stop, then hold.
	var last := count - 1
	var k := _coast(t - _times[last]) / (_times[last] - _times[last - 1])
	var origin := _origins[last] + (_origins[last] - _origins[last - 1]) * k
	var step := _rotations[last] * _rotations[last - 1].inverse()
	return Transform3D(Basis((_scaled_turn(step, k) * _rotations[last]).normalized()), origin)


## Position [param w] of the way from snapshot [param i] to the next, on a
## cubic through them. Its speed at each end is the step that led into that
## snapshot, so where one piece ends the next starts at the same velocity, and
## a piece never changes when later snapshots land. A straight lerp kinks the
## velocity at every snapshot, which shows as a tremor in bends.
func _hermite(i: int, w: float, span: float) -> Vector3:
	var a := _origins[i]
	var b := _origins[i + 1]
	var vb := (b - a) / span
	var va := vb if i == 0 else (a - _origins[i - 1]) / (_times[i] - _times[i - 1])
	var w2 := w * w
	var w3 := w2 * w
	return a * (2.0 * w3 - 3.0 * w2 + 1.0) + va * (span * (w3 - 2.0 * w2 + w)) \
		+ b * (3.0 * w2 - 2.0 * w3) + vb * (span * (w3 - w2))


## Seconds of travel [param over] seconds past the newest snapshot: full speed,
## then a linear slow-down to a stop (speed stays continuous).
static func _coast(over: float) -> float:
	if over <= EXTRAPOLATE_FULL:
		return over
	var span := EXTRAPOLATE_STOP - EXTRAPOLATE_FULL
	var easing := minf(over, EXTRAPOLATE_STOP) - EXTRAPOLATE_FULL
	return EXTRAPOLATE_FULL + easing - easing * easing / (2.0 * span)


## [param turn] scaled by [param k] (k times the angle, same axis). Axis and
## angle come from the vector part: a car that is not turning gives (0, 0, 0,
## ~1), whose get_angle() is not quite zero but has no axis.
static func _scaled_turn(turn: Quaternion, k: float) -> Quaternion:
	if turn.w < 0.0:
		turn = -turn
	var axis := Vector3(turn.x, turn.y, turn.z)
	var sine := axis.length()
	if sine < 0.000001:
		return Quaternion.IDENTITY
	return Quaternion(axis / sine, 2.0 * atan2(sine, turn.w) * k)


## Shown pose was [param from]; the buffer now says [param to] for the same
## moment. Keep showing [param from] and let the difference fade. False (and
## no correction) when the gap is a teleport.
func _carry_correction(from: Transform3D, to: Transform3D) -> bool:
	var jump := from.origin - to.origin
	if jump.length() > TELEPORT_DISTANCE:
		_corr_origin = Vector3.ZERO
		_corr_velocity = Vector3.ZERO
		_corr_rotation = Quaternion.IDENTITY
		return false
	_corr_origin += jump
	_corr_rotation = (_corr_rotation * from.basis.get_rotation_quaternion()
		* to.basis.get_rotation_quaternion().inverse()).normalized()
	return true


func _note_lag(lag: float) -> void:
	if _lags.size() < LAG_WINDOW:
		_lags.append(lag)
	else:
		_lags[_lag_next] = lag
		_lag_next = (_lag_next + 1) % LAG_WINDOW
	var low := INF
	var high := -INF
	for value: float in _lags:
		low = minf(low, value)
		high = maxf(high, value)
	_offset = low
	delay = clampf(_interval + (high - low) + DELAY_MARGIN, MIN_DELAY, MAX_DELAY)


## Snapshots before the pair around the playback time are spent, except one
## kept for the curve's starting speed.
func _trim() -> void:
	while _times.size() > 3 and _times[2] <= _play:
		_remove_first()


func _remove_first() -> void:
	_times.remove_at(0)
	_origins.remove_at(0)
	_rotations.remove_at(0)


## Teleport: forget the path, show the next snapshot as it is.
func _drop_poses() -> void:
	_times.clear()
	_origins.clear()
	_rotations.clear()
	_corr_origin = Vector3.ZERO
	_corr_velocity = Vector3.ZERO
	_corr_rotation = Quaternion.IDENTITY
	_blend_pending = false
	extrapolating = false


## A new stream (another driver, or a long gap): fresh clock, faded in from
## whatever is on screen.
func _restart() -> void:
	_drop_poses()
	_lags.clear()
	_lag_next = 0
	_interval = 0.05
	_playing = false
	_blend_pending = _has_shown
