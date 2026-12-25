extends Node

## Autoload: Music
##
## Shuffled playlist from `res://assets/Audio/Music`. Background music is the
## title screen only: [constant MENU_TRACK] loops there from boot, fades out
## over [constant MENU_FADE] and pauses when a session goes live, and comes back
## on the way out. The menu track is also on the playlist, so radios and the
## iPod can pick it. In the world, music comes from radios and car stereos
## ([RadioSpeaker]); the phone iPod can still play it on purpose. The iPod and
## Settings music slider share [member GameConfig.music_volume] (Music bus).
##
## Music states (in a session, local to each peer): while the crew's heist runs
## ([method Heists.is_running], ACTIVE or RETURN) [constant HEIST_TRACK] loops;
## while the local player is WANTED [constant WANTED_TRACK] plays instead
## (wanted wins). Tracks cross-fade over [constant STATE_FADE] on the Music
## bus (so [member GameConfig.music_volume] applies), a playing iPod song pauses
## under them, and car stereos ([member RadioSpeaker.hushed_by_state]) go quiet
## until the state ends ([signal state_changed]). State tracks are kept out of
## [member tracks], so radios and the title screen never pick them.

signal track_changed
signal play_state_changed
## The music state changed ([enum State]).
signal state_changed(state: int)
## The title screen came up ([code]true[/code]) or a session went live
## ([code]false[/code]); see [method is_on_menu]. World radios
## ([RadioSpeaker]) stay paused while it is [code]true[/code]: the title
## backdrop is the live city, and a shop radio by the menu camera played
## over the menu track.
signal menu_changed(on_menu: bool)

enum State { NONE, HEIST, WANTED }

const MUSIC_DIR := "res://assets/Audio/Music"
## Title screen loop; also a playlist / radio track.
const MENU_TRACK := "res://assets/Audio/Music/mainmenu_music.mp3"
## Seconds the title music takes to fade out when a session goes live.
const MENU_FADE := 1.2
const KNOWN_TRACKS: PackedStringArray = [
	MENU_TRACK,
	"res://assets/Audio/Music/AlexMoragn_HipHop.mp3",
	"res://assets/Audio/Music/Octosound_OldSchoolHipHop.mp3",
	"res://assets/Audio/Music/PrettyJohn_BoomBapHipHOp.mp3",
	"res://assets/Audio/Music/OgiFeelTheBeat_AmazingNight.mp3",
	"res://assets/Audio/Music/ogifeelthebeat-anyotherday.mp3",
	"res://assets/Audio/Music/ogifeelthebeat-freshie.mp3",
	"res://assets/Audio/Music/ogifeelthebeat-ogi-feel-the-beat-friendly-universum-188315.mp3",
	"res://assets/Audio/Music/ogifeelthebeat-ogi-feel-the-beat-morning-after-free-style-188319.mp3",
	"res://assets/Audio/Music/ogifeelthebeat-ogi-feel-the-beat-persona-non-grata-414219.mp3",
]
## Readable names (iPod, [method current_title]) for files whose names are
## not; any other track is titled from its file name.
const TRACK_TITLES: Dictionary = {
	"res://assets/Audio/Music/AlexMoragn_HipHop.mp3": "Alex Moragn - Hip Hop",
	"res://assets/Audio/Music/Octosound_OldSchoolHipHop.mp3": "Octosound - Old School Hip Hop",
	"res://assets/Audio/Music/PrettyJohn_BoomBapHipHOp.mp3": "Pretty John - Boom Bap Hip Hop",
	"res://assets/Audio/Music/OgiFeelTheBeat_AmazingNight.mp3": "Ogi Feel The Beat - Amazing Night",
	"res://assets/Audio/Music/ogifeelthebeat-anyotherday.mp3": "Ogi Feel The Beat - Any Other Day",
	"res://assets/Audio/Music/ogifeelthebeat-freshie.mp3": "Ogi Feel The Beat - Freshie",
	"res://assets/Audio/Music/ogifeelthebeat-ogi-feel-the-beat-friendly-universum-188315.mp3":
		"Ogi Feel The Beat - Friendly Universum",
	"res://assets/Audio/Music/ogifeelthebeat-ogi-feel-the-beat-morning-after-free-style-188319.mp3":
		"Ogi Feel The Beat - Morning After (Free Style)",
	"res://assets/Audio/Music/ogifeelthebeat-ogi-feel-the-beat-persona-non-grata-414219.mp3":
		"Ogi Feel The Beat - Persona Non Grata",
}
const AUDIO_EXTS: PackedStringArray = ["mp3", "ogg", "wav"]
## Loaded by path (not listed), so a packaged build ships them with no
## [constant KNOWN_TRACKS] line, and they stay off the playlist.
const HEIST_TRACK := "res://assets/Audio/Music/HeistMission.mp3"
const WANTED_TRACK := "res://assets/Audio/Music/WANTED_Music.mp3"
## Cross-fade length (s) between states.
const STATE_FADE := 1.6
## How often (s) the state is re-checked during a session.
const STATE_POLL := 0.5
const SILENT_DB := -60.0
## Group the police chase directors share ([method PoliceChaseDirector.wanted_heat]).
const CHASE_GROUP := &"police_chase"

var tracks: Array[Dictionary] = []
var index: int = 0

var _player: AudioStreamPlayer
var _order: PackedInt32Array = PackedInt32Array()
## path -> AudioStream ([method stream_for]).
var _streams: Dictionary = {}
var _state: int = State.NONE
## State -> AudioStreamPlayer looping its track.
var _state_players: Dictionary = {}
var _state_fades: Dictionary = {}
var _poll_left := 0.0
## An iPod song paused for a state, to pick back up after.
var _resume_playlist := false
## True on the title screen (no live session): the menu track loops.
var _on_menu := true
var _menu_fade: Tween


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_player = AudioStreamPlayer.new()
	_player.name = "Player"
	_player.bus = &"Music"
	_player.finished.connect(_on_finished)
	add_child(_player)
	_load_tracks()
	set_process(false)
	if Net != null:
		Net.session_started.connect(_on_session_started)
		Net.session_ended.connect(_on_session_ended)
	if Engine.is_editor_hint() or tracks.is_empty():
		return
	play_menu()


func _on_session_started() -> void:
	_on_menu = false
	menu_changed.emit(false)
	if _player != null and _player.stream != null and is_playing():
		_fade_out_menu()
	_poll_left = 0.0
	set_process(true)


func _on_session_ended(_reason: String) -> void:
	set_process(false)
	_set_state(State.NONE, false)
	_resume_playlist = false
	_on_menu = true
	menu_changed.emit(true)
	if tracks.is_empty():
		return
	play_menu()


## Title screen: the menu track from where it paused (or from the start), or
## the shuffled playlist when the track is missing.
func play_menu() -> void:
	var at := menu_index()
	if at < 0:
		if _player.stream == null:
			shuffle_and_play()
		else:
			play()
		return
	if index == at and _player.stream != null:
		play()
	else:
		play_index(at)


## [constant MENU_TRACK]'s index in [member tracks], -1 when missing.
func menu_index() -> int:
	for i in tracks.size():
		if String(tracks[i].get("path", "")) == MENU_TRACK:
			return i
	return -1


func is_on_menu() -> bool:
	return _on_menu


## Session start: the title music fades out, then pauses at full volume
## (so the iPod or the way back to the menu starts at the right level).
func _fade_out_menu() -> void:
	_stop_menu_fade()
	_menu_fade = create_tween()
	_menu_fade.tween_method(_set_linear.bind(_player), db_to_linear(_player.volume_db), 0.0, MENU_FADE)
	_menu_fade.tween_callback(func() -> void:
		_menu_fade = null
		pause()
		_player.volume_db = 0.0)


func _stop_menu_fade() -> void:
	if _menu_fade != null and _menu_fade.is_valid():
		_menu_fade.kill()
	_menu_fade = null
	if _player != null:
		_player.volume_db = 0.0


func track_count() -> int:
	return tracks.size()


## The track at [param path], loaded once and kept (a radio tuning in
## mid-session never reads the disk; the whole playlist is a few MB).
func stream_for(path: String) -> AudioStream:
	if path.is_empty():
		return null
	if not _streams.has(path):
		_streams[path] = load(path) as AudioStream
	return _streams[path]


## Readable name of the track at [param path] (car stereo toasts).
func title_for(path: String) -> String:
	return _title_from_path(path)


func current_title() -> String:
	if index < 0 or index >= tracks.size():
		return "No tracks"
	return String(tracks[index].get("title", "Track"))


func is_playing() -> bool:
	return _player != null and _player.playing and not _player.stream_paused


func is_paused() -> bool:
	return _player != null and _player.stream != null and _player.stream_paused


func play() -> void:
	if tracks.is_empty():
		return
	_stop_menu_fade()
	if _player.stream == null:
		play_index(index)
		return
	_player.stream_paused = false
	if not _player.playing:
		_player.play()
	play_state_changed.emit()


func pause() -> void:
	if _player == null:
		return
	_player.stream_paused = true
	play_state_changed.emit()


func toggle() -> void:
	if is_playing():
		pause()
	else:
		play()


func next() -> void:
	if tracks.is_empty():
		return
	play_index((index + 1) % tracks.size())


func previous() -> void:
	if tracks.is_empty():
		return
	if _player != null and _player.get_playback_position() > 2.0:
		play_index(index)
		return
	play_index((index - 1 + tracks.size()) % tracks.size())


func play_index(next_index: int) -> void:
	if tracks.is_empty():
		return
	index = posmod(next_index, tracks.size())
	var path := String(tracks[index].get("path", ""))
	var stream := stream_for(path)
	if stream == null:
		push_warning("[Music] could not load %s" % path)
		return
	_stop_menu_fade()
	_player.stream = stream
	_player.stream_paused = false
	_player.play()
	track_changed.emit()
	play_state_changed.emit()


func shuffle_and_play() -> void:
	_reshuffle(true)
	if not _order.is_empty():
		play_index(_order[0])


func _on_finished() -> void:
	if tracks.is_empty():
		return
	# The title screen loops its track (the shared stream never loops, so a
	# radio playing it still moves on).
	if _on_menu and menu_index() >= 0:
		play_index(menu_index())
		return
	var pos := _order.find(index)
	if pos < 0 or pos >= _order.size() - 1:
		_reshuffle(true)
		play_index(_order[0] if not _order.is_empty() else 0)
		return
	play_index(_order[pos + 1])


func _reshuffle(avoid_current: bool) -> void:
	_order = PackedInt32Array()
	for i in tracks.size():
		_order.append(i)
	for i in range(_order.size() - 1, 0, -1):
		var j := randi() % (i + 1)
		var tmp := _order[i]
		_order[i] = _order[j]
		_order[j] = tmp
	if avoid_current and _order.size() > 1 and _order[0] == index:
		var swap := _order[1]
		_order[1] = _order[0]
		_order[0] = swap


# --------------------------------------------------------------------------
# Music states
# --------------------------------------------------------------------------

func state() -> int:
	return _state


## True while a state track plays (car stereos stay quiet).
func state_active() -> bool:
	return _state != State.NONE


func _process(delta: float) -> void:
	_poll_left -= delta
	if _poll_left > 0.0:
		return
	_poll_left = STATE_POLL
	refresh_state()


## Re-reads the heist and WANTED state now (the poll does it twice a second).
func refresh_state() -> void:
	_set_state(_wanted_state(), true)


func _wanted_state() -> int:
	var local: Player = null
	if UIManager != null and is_instance_valid(UIManager.local_player):
		local = UIManager.local_player as Player
	if local != null and not local.is_dead() and is_inside_tree():
		for node: Node in get_tree().get_nodes_in_group(CHASE_GROUP):
			if node.has_method(&"wanted_heat") and float(node.call(&"wanted_heat", local)) > 0.02:
				return State.WANTED
	if Heists != null and Heists.is_running():
		return State.HEIST
	return State.NONE


func _set_state(next: int, fade: bool) -> void:
	if next == _state:
		return
	var was := _state
	_state = next
	if was != State.NONE:
		_fade_state(was, false, fade)
	if next != State.NONE:
		_fade_state(next, true, fade)
		if was == State.NONE and is_playing():
			_resume_playlist = true
			pause()
	elif _resume_playlist:
		_resume_playlist = false
		play()
	state_changed.emit(_state)


func _state_path(which: int) -> String:
	return WANTED_TRACK if which == State.WANTED else HEIST_TRACK


func _state_player(which: int) -> AudioStreamPlayer:
	var p: AudioStreamPlayer = _state_players.get(which)
	if p != null:
		return p
	var stream := stream_for(_state_path(which))
	if stream == null:
		push_warning("[Music] could not load %s" % _state_path(which))
		return null
	if "loop" in stream:
		stream.set(&"loop", true)
	p = AudioStreamPlayer.new()
	p.name = "State%d" % which
	p.bus = &"Music"
	p.stream = stream
	p.volume_db = SILENT_DB
	add_child(p)
	_state_players[which] = p
	return p


## Fades one state's player in (from where it is) or out (then stops it).
func _fade_state(which: int, on: bool, fade: bool) -> void:
	var p := _state_player(which)
	if p == null:
		return
	var old: Tween = _state_fades.get(which)
	if old != null and old.is_valid():
		old.kill()
	if on and not p.playing:
		p.volume_db = SILENT_DB
		p.play()
	var target := 1.0 if on else 0.0
	if not fade:
		_set_linear(target, p)
		if not on:
			p.stop()
		return
	var tween := create_tween()
	tween.tween_method(_set_linear.bind(p), db_to_linear(p.volume_db), target, STATE_FADE)
	if not on:
		tween.tween_callback(p.stop)
	_state_fades[which] = tween


func _set_linear(value: float, p: AudioStreamPlayer) -> void:
	p.volume_db = maxf(linear_to_db(maxf(value, 0.0001)), SILENT_DB)


## The state's player, or null before it first played (tests).
func state_player(which: int) -> AudioStreamPlayer:
	return _state_players.get(which)


func _load_tracks() -> void:
	tracks.clear()
	var found: Dictionary = {}
	for path: String in _list_music_dir():
		if path != HEIST_TRACK and path != WANTED_TRACK:
			found[path] = true
	for path: String in KNOWN_TRACKS:
		if ResourceLoader.exists(path):
			found[path] = true
	var paths: Array = found.keys()
	paths.sort()
	for path: Variant in paths:
		var p := String(path)
		if not ResourceLoader.exists(p):
			continue
		tracks.append({
			"path": p,
			"title": _title_from_path(p),
		})
	print("[Music] %d track(s)" % tracks.size())


func _list_music_dir() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	var listed := PackedStringArray()
	if ResourceLoader.has_method("list_directory"):
		listed = ResourceLoader.call("list_directory", MUSIC_DIR) as PackedStringArray
	if listed.is_empty():
		var dir := DirAccess.open(MUSIC_DIR)
		if dir != null:
			dir.list_dir_begin()
			var name := dir.get_next()
			while name != "":
				if not dir.current_is_dir():
					listed.append(name)
				name = dir.get_next()
			dir.list_dir_end()
	for raw: String in listed:
		var name := raw.trim_suffix(".remap").trim_suffix(".import")
		var ext := name.get_extension().to_lower()
		if not AUDIO_EXTS.has(ext):
			continue
		var path := MUSIC_DIR.path_join(name)
		if ResourceLoader.exists(path):
			out.append(path)
	return out


func _title_from_path(path: String) -> String:
	if TRACK_TITLES.has(path):
		return String(TRACK_TITLES[path])
	return path.get_file().get_basename().replace("_", " ")
