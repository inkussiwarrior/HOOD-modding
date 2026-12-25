class_name RadioSpeaker
extends AudioStreamPlayer3D

## Positional "station" for world radios and car stereos. Turning it on tunes
## into a random track from [member Music.tracks] a few seconds in
## ([constant MID_SONG_MAX]), as if the station had been playing; when the song ends another random one
## follows. Plays on [constant GameConfig.RADIO_BUS] (the Music bus: the Music
## slider), [constant VOLUME_TRIM_DB] under the level its owner sets. Local to
## each peer: the on/off state is what replicates.
##
## Past [member max_distance] (plus a margin) from the camera the stream is
## paused so a block of radios left on costs nothing.
##
## On the title screen ([method Music.is_on_menu]) every radio is paused the
## same way ([method menu_quiet]): the menu backdrop is the live city, and the
## Downtown Hardware shop radio by the menu camera played over the menu track.
## It picks up where it paused when the session goes live
## ([signal Music.menu_changed]).
##
## Ranges ([member max_distance] / [member unit_size], inverse distance with
## a linear fade to 0 at max_distance): [constant WORLD_RANGE] for the radio
## prop, [constant SHOP_RANGE] for the shop radios (the same voice up close,
## a shorter tail so a street of shops is not a wall of music), and
## [constant CAR_RANGE] for car stereos.
##
## Car stereos set [member hushed_by_state]: while [method Music.state_active]
## (heist or WANTED music) they fade out and pause, then fade back in.
##
## [method set_flat] turns it into background music for the local car
## occupants: no distance falloff, no panning, never culled, on
## [constant GameConfig.CAR_RADIO_BUS] at the owner's own level (no
## [constant VOLUME_TRIM_DB]). The same voice keeps playing, so the song never
## restarts or seeks.
##
## Car stereos follow a station ([member follows_station], [method set_station]):
## the song and the [method clock] time it was at 0 s come from the car (the
## server picks them, every peer gets the same), so every peer plays the same
## song at the same point and the song carries on while the stereo is off. It
## never picks a song itself; at the end of one it waits for the car's next.
## Starting deep into an MP3 plays a copy of the song's data cut at that point
## ([method cut_mp3], built on a worker thread) instead of seeking: an MP3 seek
## scans the file from the start on the main thread (about 0.55 ms per second
## of song, 220 ms at 400 s).

## Every radio's own level is halved (amplitude x 0.5, -6.02 dB) on top of
## what the radio prop ([member SwitchProp.music_volume_db]) or the car sets,
## applied once in [method _ready] (Hot Fixes 0.14.23: radios were too loud).
## Not inside the car ([method set_flat]): the cabin keeps the car's level.
const VOLUME_TRIM_DB := -6.0206
const CULL_CHECK := 0.5
const CULL_MARGIN := 4.0
const PANNING := 0.6
## Latest point (seconds) a radio tunes in at when it comes on mid-song.
const MID_SONG_MAX := 6.0
const HUSH_FADE := 1.2
const HUSH_DB := -60.0
## Station stereos: how far (seconds) the voice may sit off the station's
## point before it is put back on it (cull and hush pauses stall the voice).
const STATION_SLACK := 1.0
## Station stereos start a song this far in (seconds) or less with a plain
## seek (under ~2 ms); later points play a cut copy ([method cut_mp3]).
const CUT_FROM := 3.0
## World radios (the radio prop, [member SwitchProp.music_range]): fills a
## room and carries a bit past its door. Was 16 m with unit size 3.
const WORLD_RANGE := 36.0
const WORLD_UNIT_SIZE := 8.0
## Shop radios (scenes/props/shop_radio.tscn): heard through the shop and
## out by the door, fading in the street.
const SHOP_RANGE := 24.0
## Car stereos heard from outside the car. Was 30 m with unit size 7.
const CAR_RANGE := 42.0
const CAR_UNIT_SIZE := 10.0

## Goes quiet while the Music state track plays (car stereos). Set before it
## enters the tree.
var hushed_by_state := false
## Plays the station set by [method set_station] instead of random picks.
## Set before it enters the tree.
var follows_station := false

var _on := false
var _hushed := false
var _base_db := 0.0
## The level the owner set (radio prop, car), before [constant VOLUME_TRIM_DB].
var _own_db := 0.0
var _hush_tween: Tween
var _culled := false
var _check_left := 0.0
var _last_index := -1
var _flat := false
var _world_range := WORLD_RANGE
var _station_path := ""
var _station_t0 := 0.0
## Song the voice plays and the song time its stream starts at (a cut copy
## starts part way in).
var _playing_path := ""
var _play_offset := 0.0
## Worker task building a cut copy (-1: none), what it writes into, and the
## song it is for.
var _cut_task := -1
var _cut_out: Array = []
var _cut_path := ""
var _cut_length := 0.0
## Where a song tuned while culled starts once back in earshot (-1: none).
## It is not started paused: a voice only starts on its next physics step,
## so a pause set right after [method play] is lost and it played anyway.
var _held_from := -1.0


## Seconds on this peer's clock. Station times ([method set_station]) are on it.
static func clock() -> float:
	return Time.get_ticks_usec() / 1000000.0


func _ready() -> void:
	bus = GameConfig.RADIO_BUS
	if max_distance <= 0.0:
		max_distance = WORLD_RANGE
	_world_range = max_distance
	attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	panning_strength = PANNING
	finished.connect(_on_finished)
	set_process(false)
	if Music != null:
		Music.menu_changed.connect(_on_menu_changed)
	_own_db = volume_db
	volume_db += VOLUME_TRIM_DB
	_base_db = volume_db
	if hushed_by_state and Music != null:
		Music.state_changed.connect(_on_music_state)
		_hush(Music.state_active(), false)


func _exit_tree() -> void:
	_drop_cut()


func is_hushed() -> bool:
	return _hushed


## True while radios stay silent: the title screen is up (no live session).
static func menu_quiet() -> bool:
	return Music != null and Music.is_on_menu()


## Paused: out of earshot, or on the title screen ([method menu_quiet]).
func is_culled() -> bool:
	return _culled


func _on_menu_changed(_on_menu: bool) -> void:
	_check_left = 0.0
	if _on and is_inside_tree():
		_update_cull()


func is_flat() -> bool:
	return _flat


## Local only. [code]true[/code]: heard at a constant level from anywhere
## (the listener rides in the car this sits in). [code]false[/code]: a
## positional world sound again. Switching only changes how the playing voice
## is mixed: no restart, no seek.
func set_flat(on: bool) -> void:
	if on == _flat:
		return
	_flat = on
	attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED if on \
		else AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	panning_strength = 0.0 if on else PANNING
	# max_distance also fades the voice out linearly; 0 turns that off.
	max_distance = 0.0 if on else _world_range
	# Inside the car: the cabin bus at the car's own level (the pre-0.14.23
	# in-car level); outside: back on the radio bus, trimmed like every radio.
	var cabin := on and AudioServer.get_bus_index(String(GameConfig.CAR_RADIO_BUS)) >= 0
	bus = GameConfig.CAR_RADIO_BUS if cabin else GameConfig.RADIO_BUS
	_set_base_db(_own_db if cabin else _own_db + VOLUME_TRIM_DB)
	_check_left = 0.0
	if on and _culled and not menu_quiet():
		_culled = false
		_wake()


## The voice's resting level. Hushed it stays at [constant HUSH_DB] (the
## fade back in goes to the new level); mid fade-in it jumps there.
func _set_base_db(db: float) -> void:
	_base_db = db
	if _hushed:
		return
	if _hush_tween != null and _hush_tween.is_valid():
		_hush_tween.kill()
	volume_db = _base_db


func _on_music_state(_state: int) -> void:
	_hush(Music.state_active(), true)


func _hush(on: bool, fade: bool) -> void:
	if on == _hushed:
		return
	_hushed = on
	if _hush_tween != null and _hush_tween.is_valid():
		_hush_tween.kill()
	if not fade:
		volume_db = HUSH_DB if on else _base_db
		stream_paused = _culled or on
		if not on:
			_sync_station()
		return
	if not on:
		stream_paused = _culled
		_sync_station()
	_hush_tween = create_tween()
	_hush_tween.tween_property(self, ^"volume_db", HUSH_DB if on else _base_db, HUSH_FADE)
	if on:
		_hush_tween.tween_callback(func() -> void: stream_paused = true)


func is_on() -> bool:
	return _on


func set_on(on: bool) -> void:
	if on == _on:
		return
	_on = on
	_culled = menu_quiet()
	_held_from = -1.0
	if not _on:
		_drop_cut()
		stop()
		stream = null
		_playing_path = ""
		set_process(false)
		return
	if follows_station:
		_sync_station()
	else:
		_tune(true)
	set_process(true)


func _process(delta: float) -> void:
	if _cut_task >= 0 and WorkerThreadPool.is_task_completed(_cut_task):
		_finish_cut()
	_check_left -= delta
	if _check_left > 0.0:
		return
	_check_left = CULL_CHECK
	_update_cull()


func _update_cull() -> void:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var far := not _flat and cam != null \
			and cam.global_position.distance_to(global_position) > max_distance + CULL_MARGIN
	far = far or menu_quiet()
	if far == _culled:
		return
	_culled = far
	if far:
		stream_paused = true
	else:
		_wake()


## Back in earshot: a song tuned while culled starts now; a paused voice
## carries on; a station stereo re-syncs.
func _wake() -> void:
	if _held_from >= 0.0 and stream != null:
		var from := _held_from
		_held_from = -1.0
		play(from)
	stream_paused = _hushed
	_sync_station()


func _tune(mid_song: bool) -> void:
	if Music == null:
		return
	var tracks: Array = Music.tracks
	if tracks.is_empty():
		return
	var pick := randi() % tracks.size()
	if tracks.size() > 1 and pick == _last_index:
		pick = (pick + 1 + randi() % (tracks.size() - 1)) % tracks.size()
	_last_index = pick
	var song := Music.stream_for(String(tracks[pick].get("path", "")))
	if song == null:
		return
	stream = song
	var start := 0.0
	if mid_song:
		# MP3 seeks scan the file up to the start point on the main thread
		# (about 0.5 ms per second of song): a start 80% into a two-minute
		# track was a 60 ms hitch the moment a radio came on or woke up.
		start = randf_range(0.0, minf(MID_SONG_MAX, song.get_length() * 0.8))
	if _culled:
		# Out of earshot or on the title screen: it starts when heard ([method _wake]).
		if playing:
			stop()
		_held_from = start
		return
	play(start)
	stream_paused = _hushed


func _on_finished() -> void:
	if follows_station:
		# The car sends the next song when the station's clock runs out.
		_playing_path = ""
		return
	if _on:
		_tune(false)


# --------------------------------------------------------------------------
# Station (car stereos)
# --------------------------------------------------------------------------

## Station stereos: play [param path], which was at 0 s at [param t0]
## ([method clock]). Plays at once while on, else when switched on.
func set_station(path: String, t0: float) -> void:
	if path == _station_path and absf(t0 - _station_t0) < 0.02:
		return
	_station_path = path
	_station_t0 = t0
	_sync_station()


func station_path() -> String:
	return _station_path


## Where the station is in its song now (seconds).
func station_position() -> float:
	return clock() - _station_t0


## The song the voice is playing ("" when silent or still cutting).
func playing_path() -> String:
	return _playing_path


## The voice's point in its song (seconds), -1 when silent.
func song_position() -> float:
	if _playing_path.is_empty() or stream == null:
		return -1.0
	return _play_offset + get_playback_position()


## True while a cut copy is being built for the station.
func is_cutting() -> bool:
	return _cut_task >= 0


## Puts the voice on the station's song and point, unless it is already
## within [constant STATION_SLACK] of it (or a cut for it is on the way).
## Culled or hushed it waits: coming back calls this again.
func _sync_station() -> void:
	if not follows_station or not _on or _culled or _hushed or Music == null:
		return
	var song := Music.stream_for(_station_path)
	if song == null:
		_halt()
		return
	var length := song.get_length()
	var at := maxf(station_position(), 0.0)
	if length > 0.0 and at >= length - 0.05:
		# Ran out here first: quiet until the car sends the next song.
		_halt()
		return
	if _playing_path == _station_path and absf(song_position() - at) <= STATION_SLACK:
		return
	if _cut_task >= 0 and _cut_path == _station_path:
		return
	_drop_cut()
	if _playing_path != _station_path:
		_halt()
	var mp3 := song as AudioStreamMP3
	if at <= CUT_FROM or mp3 == null or length <= 0.0:
		_play(song, _station_path, 0.0, at)
		return
	_cut_path = _station_path
	_cut_length = length
	_cut_out = []
	_cut_task = WorkerThreadPool.add_task(cut_job(mp3, at / length, _cut_out), false, "radio cut")
	set_process(true)


func _play(song: AudioStream, path: String, offset: float, from: float) -> void:
	if _culled:
		# Culled while a cut was built: [method _wake] re-syncs it.
		_halt()
		return
	stream = song
	_playing_path = path
	_play_offset = offset
	play(maxf(from, 0.0))
	stream_paused = _hushed


func _halt() -> void:
	if playing or stream != null:
		stop()
	_playing_path = ""


func _finish_cut() -> void:
	WorkerThreadPool.wait_for_task_completion(_cut_task)
	_cut_task = -1
	var cut: AudioStream = _cut_out[0] if not _cut_out.is_empty() else null
	_cut_out = []
	if cut == null or not _on or _cut_path != _station_path:
		return
	# Where the copy starts in the song, from what it lost off the front.
	var start := maxf(_cut_length - cut.get_length(), 0.0)
	_play(cut, _cut_path, start, station_position() - start)


## Waits out a running cut (a few ms at most) and forgets it.
func _drop_cut() -> void:
	if _cut_task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_cut_task)
	_cut_task = -1
	_cut_out = []
	_cut_path = ""


## Byte in MP3 [param data] [param share] (0..1) of the way through the
## audio, past any ID3v2 tag. Exact for constant bitrate files (every track
## in assets/Audio/Music is 256 kbps CBR), close for variable ones.
static func mp3_offset(data: PackedByteArray, share: float) -> int:
	var head := 0
	if data.size() > 10 and data[0] == 0x49 and data[1] == 0x44 and data[2] == 0x33:
		head = 10 + ((data[6] & 0x7f) << 21 | (data[7] & 0x7f) << 14 \
			| (data[8] & 0x7f) << 7 | (data[9] & 0x7f))
		if data[5] & 0x10:
			head += 10
	head = clampi(head, 0, data.size())
	return head + int(float(data.size() - head) * clampf(share, 0.0, 1.0))


## A new MP3 stream of [param data] from byte [param offset] on (the decoder
## finds the next frame itself).
static func cut_mp3(data: PackedByteArray, offset: int) -> AudioStreamMP3:
	var cut := AudioStreamMP3.new()
	cut.data = data.slice(offset)
	return cut


## Worker task: [param song] cut [param share] (0..1) of the way in
## ([method cut_mp3]) into [param out]. Reading the song's data copies it
## (2 ms for a 17 MB track), so that happens on the worker too. Made in a
## static function so the lambda holds no node.
static func cut_job(song: AudioStreamMP3, share: float, out: Array) -> Callable:
	return func() -> void:
		var data := song.data
		out.append(cut_mp3(data, mp3_offset(data, share)))


## The track [param step] places after (1) or before (-1) [param path] in
## [member Music.tracks], wrapping; the first track when [param path] is not
## in the list.
static func step_track(path: String, step: int) -> String:
	var tracks: Array = Music.tracks if Music != null else []
	if tracks.is_empty():
		return ""
	var at := -1
	for i in tracks.size():
		if String(tracks[i].get("path", "")) == path:
			at = i
			break
	var next := 0 if at < 0 else wrapi(at + step, 0, tracks.size())
	return String(tracks[next].get("path", ""))


## A random track from [member Music.tracks], not [param avoid] when there
## is another.
static func pick_track(avoid: String) -> String:
	var tracks: Array = Music.tracks if Music != null else []
	if tracks.is_empty():
		return ""
	var pick := String(tracks[randi() % tracks.size()].get("path", ""))
	if pick == avoid and tracks.size() > 1:
		pick = step_track(avoid, 1 + randi() % (tracks.size() - 1))
	return pick
