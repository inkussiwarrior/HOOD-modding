extends AudioStreamPlayer3D

## City-wide ambient bed. A single elevated source with a huge unit size so the
## streets stay full of city noise without a hard drop-off at the block edge.
## Volume lives on the Ambience bus via [member GameConfig.ambience_volume].

const CITY_STREAM := preload("res://assets/Audio/Ambience/city_ambience.mp3")


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	process_mode = Node.PROCESS_MODE_ALWAYS
	bus = &"Ambience"
	attenuation_model = ATTENUATION_INVERSE_DISTANCE
	doppler_tracking = DOPPLER_TRACKING_DISABLED
	var clip := CITY_STREAM
	if clip is AudioStreamMP3:
		(clip as AudioStreamMP3).loop = true
	stream = clip
	if not playing:
		play()
