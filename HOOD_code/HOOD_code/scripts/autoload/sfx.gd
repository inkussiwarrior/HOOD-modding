extends Node

## Autoload: Sfx
##
## Mixes synthesised placeholders with shipped clips. UI clicks live on the
## `UI` bus; world / place / combat stay on `Sfx`. To replace a sound:
##   Sfx.register(&"ui_click", preload("res://audio/click.wav"), &"UI")

const MIX_RATE := 22050
const UI_VOICES := 8
## A money printer printing cash ([MoneyPrinterRack], every peer, at the
## printer). Placeholder until a clip sits at this path with any of
## [constant CLIP_EXTENSIONS]: it is picked up on the next start, no code.
const PRINTER_PRINT_CLIP := "res://assets/Audio/SFX/Items/Printer_Print"
## The local player taking a hit ([method Player._play_hurt_sound]): a
## procedural placeholder grunt (tools/gen_hurt_grunt.py) until a real clip
## replaces this file.
const PLAYER_HURT_CLIP := "res://assets/Audio/Placeholder/player_hurt"
## A knocked-over street lamp's wires snapping ([ElectricBurst]): a
## procedural placeholder (tools/gen_pole_zap.py) until a real clip replaces
## this file.
const POLE_ZAP_CLIP := "res://assets/Audio/Placeholder/pole_zap"
## A running water pump's motor loop ([WaterPump], every peer, only while it
## pumps): a procedural placeholder (tools/gen_pump_hum.py, loop points in its
## .import) until a real clip replaces this file.
const PUMP_HUM_CLIP := "res://assets/Audio/Placeholder/pump_hum"
const CLIP_EXTENSIONS: Array[String] = [".wav", ".ogg", ".mp3"]
const WATER_SPRAY_CLIP := "res://assets/Audio/SFX/Items/Water_Spray"

enum Wave { SINE, SQUARE, SAW, NOISE }

var _library: Dictionary = {}
var _buses: Dictionary = {}
var _ui_players: Array[AudioStreamPlayer] = []
var _next_voice := 0
## id -> its own AudioStreamPlayer ([method play_ui_mono]).
var _mono_players: Dictionary = {}
var master_enabled := true


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_library()
	for i in UI_VOICES:
		var p := AudioStreamPlayer.new()
		p.bus = &"Sfx"
		p.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(p)
		_ui_players.append(p)


func register(id: StringName, stream: AudioStream, bus: StringName = &"Sfx") -> void:
	if stream == null:
		return
	_library[id] = stream
	_buses[id] = bus


func has_sound(id: StringName) -> bool:
	return _library.has(id)


func stream(id: StringName) -> AudioStream:
	return _library.get(id) as AudioStream


func _bus_for(id: StringName) -> StringName:
	return _buses.get(id, &"Sfx") as StringName


## Non-positional playback, used by the UI. Returns the voice it played on
## (null when nothing played).
func play_ui(id: StringName, volume_db: float = -10.0, pitch: float = 1.0) -> AudioStreamPlayer:
	if not master_enabled or not _library.has(id):
		return null
	var p := _ui_players[_next_voice]
	_next_voice = (_next_voice + 1) % UI_VOICES
	p.stream = _library[id]
	p.bus = _bus_for(id)
	p.volume_db = volume_db
	p.pitch_scale = pitch * randf_range(0.97, 1.03)
	p.play()
	return p


## Cuts [param id] short on every UI voice playing it (the ring when the
## session ends).
func stop_ui(id: StringName) -> void:
	var sound := _library.get(id) as AudioStream
	if sound == null:
		return
	for p: AudioStreamPlayer in _ui_players:
		if p.playing and p.stream == sound:
			p.stop()


## [method play_ui] on one voice kept for [param id]: a new play restarts it
## instead of stacking (dialogue type clicks).
func play_ui_mono(id: StringName, volume_db: float = -10.0, pitch: float = 1.0) -> void:
	if not master_enabled or not _library.has(id):
		return
	var p := _mono_players.get(id) as AudioStreamPlayer
	if p == null:
		p = AudioStreamPlayer.new()
		p.process_mode = Node.PROCESS_MODE_ALWAYS
		p.stream = _library[id]
		p.bus = _bus_for(id)
		add_child(p)
		_mono_players[id] = p
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.play()


## The one voice [method play_ui_mono] keeps for [param id], or null.
func mono_player(id: StringName) -> AudioStreamPlayer:
	return _mono_players.get(id) as AudioStreamPlayer


## One-shot positional playback. The player frees itself when finished.
## [param max_db] caps [param volume_db] plus the distance gain (Godot's
## default 3 dB): near the listener a louder [param volume_db] gains nothing
## past it, so a clip that must be louder up close raises both (the dumpster
## and ATM pick sounds). Godot 4.7 mixes caps over the inspector's +6 dB.
func play_at(id: StringName, parent: Node3D, volume_db: float = -6.0,
		pitch: float = 1.0, max_distance: float = 25.0, unit_size: float = 4.0,
		max_db: float = 3.0) -> AudioStreamPlayer3D:
	if not master_enabled or not _library.has(id) or parent == null or not parent.is_inside_tree():
		return null
	var p := AudioStreamPlayer3D.new()
	p.stream = _library[id]
	p.bus = _bus_for(id)
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.unit_size = unit_size
	p.max_distance = max_distance
	p.max_db = max_db
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	parent.add_child(p)
	p.play()
	p.finished.connect(p.queue_free)
	return p


# --------------------------------------------------------------------------
# Synthesis
# --------------------------------------------------------------------------

func _build_library() -> void:
	_library[&"ui_hover"] = _tone(880.0, 980.0, 0.045, Wave.SQUARE, 0.16, 0.5)
	_library[&"ui_click"] = _tone(520.0, 300.0, 0.075, Wave.SQUARE, 0.22, 0.35)
	_library[&"billiard_click"] = _tone(1900.0, 1500.0, 0.04, Wave.SQUARE, 0.2, 0.8)
	_library[&"billiard_cushion"] = _tone(160.0, 90.0, 0.08, Wave.NOISE, 0.2, 0.6)
	_library[&"billiard_pocket"] = _tone(220.0, 120.0, 0.18, Wave.NOISE, 0.24, 0.5)
	_library[&"billiard_cue"] = _tone(900.0, 600.0, 0.05, Wave.NOISE, 0.26, 0.6)
	_library[&"slot_tick"] = _tone(1400.0, 1250.0, 0.025, Wave.SQUARE, 0.12, 0.8)
	_library[&"slot_stop"] = _tone(420.0, 260.0, 0.07, Wave.SQUARE, 0.2, 0.5)
	_library[&"slot_win"] = _arp([523.0, 659.0, 784.0, 1046.0, 784.0, 1046.0, 1318.0], 0.06, Wave.SQUARE, 0.2)
	_library[&"card_deal"] = _tone(2600.0, 1800.0, 0.04, Wave.NOISE, 0.22, 0.7)
	_library[&"ui_open"] = _tone(300.0, 720.0, 0.11, Wave.SQUARE, 0.18, 0.6)
	_library[&"ui_close"] = _tone(700.0, 260.0, 0.10, Wave.SQUARE, 0.18, 0.5)
	_library[&"ui_error"] = _tone(160.0, 110.0, 0.20, Wave.SAW, 0.20, 0.7)
	_library[&"pickup"] = _arp([660.0, 880.0, 1180.0], 0.055, Wave.SQUARE, 0.20)
	_library[&"phone_ring"] = _arp([1320.0, 1046.0, 1320.0, 1046.0, 1320.0, 1046.0,
		1320.0, 1046.0, 1320.0, 1046.0], 0.05, Wave.SQUARE, 0.16)
	_library[&"phone_dial"] = _dial()
	_library[&"craft_done"] = _arp([523.0, 659.0, 784.0, 1046.0], 0.075, Wave.SINE, 0.24)
	_library[&"objective_done"] = _arp([392.0, 523.0, 659.0, 784.0], 0.065, Wave.SINE, 0.26)
	_library[&"money"] = _arp([980.0, 1320.0], 0.07, Wave.SINE, 0.22)
	_library[&"place"] = _tone(240.0, 170.0, 0.09, Wave.NOISE, 0.26, 0.4)
	register(&"place", preload("res://assets/Audio/SFX/UI/BUTTONS/UI_button20.wav"), &"Sfx")
	register(&"ui_phone_hover", preload("res://assets/Audio/SFX/UI/BUTTONS/UI_button11.wav"), &"UI")
	register(&"ui_phone_click", preload("res://assets/Audio/SFX/UI/BUTTONS/UI_button12.wav"), &"UI")
	var menu_hover := preload("res://assets/Audio/SFX/UI/BUTTONS/UI_button18.wav")
	var menu_click := preload("res://assets/Audio/SFX/UI/BUTTONS/UI_button19.wav")
	register(&"ui_hover", menu_hover, &"UI")
	register(&"ui_click", menu_click, &"UI")
	register(&"ui_menu_hover", menu_hover, &"UI")
	register(&"ui_menu_click", menu_click, &"UI")
	_library[&"destroy"] = _tone(320.0, 90.0, 0.17, Wave.NOISE, 0.28, 0.5)
	_library[&"footstep"] = _tone(210.0, 130.0, 0.06, Wave.NOISE, 0.15, 0.3)
	register(&"foot_steps", preload("res://assets/Audio/SFX/Weapons/foot_steps.mp3"), &"Sfx")
	_library[&"jump"] = _tone(340.0, 520.0, 0.07, Wave.SQUARE, 0.15, 0.4)
	_library[&"land"] = _tone(200.0, 90.0, 0.10, Wave.NOISE, 0.22, 0.35)
	_library[&"talk_blip"] = _tone(620.0, 640.0, 0.035, Wave.SQUARE, 0.12, 0.5)
	_library[&"switch_click"] = _tone(420.0, 880.0, 0.07, Wave.SQUARE, 0.16, 0.45)
	_library[&"melee_whoosh"] = _tone(280.0, 90.0, 0.11, Wave.NOISE, 0.22, 0.45)
	_library[&"melee_hit"] = _tone(140.0, 60.0, 0.14, Wave.NOISE, 0.30, 0.4)
	# A round cracking past the local player's head (Projectile._check_whiz).
	_library[&"bullet_whiz"] = _tone(2600.0, 700.0, 0.13, Wave.SINE, 0.16, 0.55)
	register(&"gunshot", preload("res://assets/Audio/SFX/Weapons/pistol_shot.mp3"), &"Sfx")
	# Automatic (rifle-class) guns: CombatController._fx plays it on every peer.
	register(&"rifle", preload("res://assets/Audio/SFX/Weapons/M4_Fire.WAV"), &"Sfx")
	# The board touching down from the air, and (pitched up) the ollie pop
	# (SkateController: the rider locally, observe() on every other peer).
	register(&"skate_land", preload("res://assets/Audio/SFX/Skate/Skate_Land.MP3"), &"Sfx")
	# A car striking a body (Vehicle._server_hit -> _rpc_body_hit, every peer, at the body).
	register(&"body_hit", preload("res://assets/Audio/SFX/Vehicles/Body_Hit.WAV"), &"Sfx")
	# A car hitting something solid (Vehicle.play_impact, from the dent strike
	# on every peer) and a car knocking a street lamp over (StreetLamp._go_down).
	register(&"car_impact", preload("res://assets/Audio/SFX/Vehicles/car_impact.mp3"), &"Sfx")
	register(&"pole_impact", preload("res://assets/Audio/SFX/Vehicles/pole_impact.mp3"), &"Sfx")
	var driving_loop := preload("res://assets/Audio/SFX/Vehicles/Car2_Engine_Loop.ogg") as AudioStreamOggVorbis
	if driving_loop != null:
		driving_loop.loop = true
	register(&"car2_engine_loop", driving_loop, &"Sfx")
	register(&"car2_engine_start", preload("res://assets/Audio/SFX/Vehicles/Car2_Engine_Start_Up.ogg"), &"Sfx")
	register(&"car2_engine_off", preload("res://assets/Audio/SFX/Vehicles/Car2_Engine_Turning_Off.ogg"), &"Sfx")
	register(&"car_engine_loop", preload("res://assets/Audio/SFX/Vehicles/Car_Engine_Loop.ogg"), &"Sfx")
	register(&"car_engine_loop_2", preload("res://assets/Audio/SFX/Vehicles/Car_Engine_Loop_2.ogg"), &"Sfx")
	# Rear tyres sliding sideways (Vehicle._refresh_squeal): the MAVS rubber
	# squeal, looped on a copy so the addon's own cars keep their one-shot.
	var squeal := preload("res://addons/M.A.V.S/Vehicle/Modular Components/rubber_sound.mp3").duplicate() as AudioStreamMP3
	if squeal != null:
		squeal.loop = true
	register(&"car_tyre_squeal", squeal, &"Sfx")
	register(&"car_parking_brake", preload("res://assets/Audio/SFX/Vehicles/Car_Parking_Brake.ogg"), &"Sfx")
	register(&"car_door_close", preload("res://assets/Audio/SFX/Vehicles/Car_Door_Close.ogg"), &"Sfx")
	register(&"car_door_open", preload("res://assets/Audio/SFX/Vehicles/Car_Door_Open.ogg"), &"Sfx")
	register(&"car_trunk_open", preload("res://assets/Audio/SFX/Vehicles/Car_Trunk_Open.ogg"), &"Sfx")
	register(&"car_horn", preload("res://assets/Audio/SFX/Vehicles/Car_Horn.ogg"), &"Sfx")
	register(&"car_horn_1", preload("res://assets/Audio/SFX/Vehicles/carhorn01.mp3"), &"Sfx")
	register(&"car_horn_2", preload("res://assets/Audio/SFX/Vehicles/carhorn02.mp3"), &"Sfx")
	# A suspicion eye popping up over an NPC.
	register(&"suspicion", preload("res://assets/Audio/SFX/UI/sus_sfx.mp3"), &"UI")
	# One click per typed letter in NPC dialogue and phone calls (Typewriter.click_sound).
	register(&"dialogue_type", preload("res://assets/Audio/SFX/UI/ClickSoundForDialogue.mp3"), &"UI")
	# Citizens fleeing gunfire (one picked at random, Npc.SCREAMS).
	register(&"npc_scream_1", preload("res://assets/Audio/SFX/NPCs/man_scream_01.mp3"), &"Sfx")
	register(&"npc_scream_2", preload("res://assets/Audio/SFX/NPCs/man_scream_02.mp3"), &"Sfx")
	register(&"mission_completed", preload("res://assets/Audio/SFX/Objectives/MissionCompleted.mp3"), &"UI")
	register(&"real_estate_bought", preload("res://assets/Audio/SFX/Objectives/BaughtRealEstate.mp3"), &"UI")
	register(&"car_horn_3", preload("res://assets/Audio/SFX/Vehicles/carhorn03.mp3"), &"Sfx")
	register(&"shotgun", preload("res://assets/Audio/SFX/Weapons/Shotgun_Fire_V2.wav"), &"Sfx")
	# Reload clips: [member ItemData.reload_sound] names them per gun.
	register(&"shotgun_reload", preload("res://assets/Audio/SFX/Weapons/Shotgun_Reload_V2.wav"), &"Sfx")
	register(&"pistol_reload", preload("res://assets/Audio/SFX/Weapons/Pistol_Reload.wav"), &"Sfx")
	register(&"rifle_reload", preload("res://assets/Audio/SFX/Weapons/Rifle_Reload.wav"), &"Sfx")
	_library[&"empty_click"] = _tone(420.0, 280.0, 0.05, Wave.SQUARE, 0.18, 0.3)
	_library[&"grenade_tick"] = _tone(1480.0, 860.0, 0.045, Wave.SQUARE, 0.2, 0.35)
	register(&"door_hit", preload("res://assets/Audio/SFX/Door/door_hit.mp3"), &"Sfx")
	register(&"breached_door", preload("res://assets/Audio/SFX/Door/breached_door.mp3"), &"Sfx")
	# Swing doors opened with E or a resident's key (SwingDoor._play_open_sound).
	register(&"door_open", preload("res://assets/Audio/SFX/Door/Door_Open.mp3"), &"Sfx")
	# The local player's own pocket pickups (Inventory._play_pickup).
	register(&"item_pickup", preload("res://assets/Audio/SFX/Items/Item_Pickup.mp3"), &"Sfx")
	# Eating or drinking anything (Player._feedback, the water cooler), at the eater.
	register(&"drink_swallow", preload("res://assets/Audio/SFX/Items/DrinkAndSwallow.mp3"), &"Sfx")
	register(&"purchase", preload("res://assets/Audio/SFX/Purchase/purchase.mp3"), &"Sfx")
	register(&"explosion", preload("res://assets/Audio/SFX/Weapons/medium_explosion.mp3"), &"Sfx")
	_library[&"coffee_brew"] = _tone(85.0, 160.0, 0.95, Wave.NOISE, 0.24, 0.75)
	_library[&"fuel_pour"] = _tone(60.0, 120.0, 1.3, Wave.NOISE, 0.22, 0.8)
	_library[&"coffee_done"] =_arp([392.0, 523.0, 659.0], 0.06, Wave.SINE, 0.20)
	_library[&"grind_loop"] = _tone(70.0, 130.0, 0.55, Wave.NOISE, 0.28, 0.7)
	_library[&"grind_done"] = _arp([220.0, 330.0, 196.0], 0.07, Wave.SQUARE, 0.22)
	_library[&"retch"] = _tone(150.0, 95.0, 0.28, Wave.SAW, 0.18, 0.5)
	_library[&"vomit"] = _tone(190.0, 60.0, 1.1, Wave.NOISE, 0.3, 0.22)
	# Water pump running (WaterPump, looped while it pumps: the clip at
	# PUMP_HUM_CLIP) and a sprinkler frame's spray onto the pots under its grow
	# light (WaterSprinkler, every few seconds). Placeholders; a spray clip at
	# WATER_SPRAY_CLIP (+ .wav / .ogg / .mp3) replaces its own.
	_register_clip(&"pump_hum", PUMP_HUM_CLIP, &"Sfx")
	if stream(&"pump_hum") is AudioStreamWAV:
		looped_wav(stream(&"pump_hum") as AudioStreamWAV)
	_library[&"water_spray"] = _water_spray()
	_register_clip(&"water_spray", WATER_SPRAY_CLIP, &"Sfx")
	_library[&"printer_print"] = _printer_print()
	_register_clip(&"printer_print", PRINTER_PRINT_CLIP, &"Sfx")
	_register_clip(&"player_hurt", PLAYER_HURT_CLIP, &"Sfx")
	_register_clip(&"pole_zap", POLE_ZAP_CLIP, &"Sfx")
	# One drag per smoke (Player._begin_smoke -> _rpc_smoke_sound), at the smoker.
	register(&"smoking_cigarette", preload("res://assets/Audio/SFX/Items/Smoking_Cigarette.MP3"), &"Sfx")
	# Sectional garage doors opening or shutting (SwingDoor._play_garage_sound).
	register(&"garage_door", preload("res://assets/Audio/SFX/Door/Garage_Door.MP3"), &"Sfx")
	# The crafting bench press starting (CraftingTable._start_smelt).
	register(&"crafting_table_craft", preload("res://assets/Audio/SFX/Crafting/CraftingTable_Craft.MP3"), &"Sfx")
	# A planted drill running, looped on the rig ([method looped_wav], drill.gd).
	register(&"drill_working", looped_wav(preload("res://assets/Audio/SFX/Items/Drill_Working.WAV")), &"Sfx")
	# A door lock's pin game opening (SwingDoor._offer_lockpick).
	register(&"lockpick_start", preload("res://assets/Audio/SFX/Items/Start_Lockpick.WAV"), &"Sfx")
	# Searching a dumpster (its Interactable), a lockpick tried on an ATM.
	register(&"dumpster_atm_interact", preload("res://assets/Audio/SFX/Items/Dumpster_ATM_Interact.WAV"), &"Sfx")

	# Boot intro (BootIntro): the tube's static on, a kick per AOZ letter, the zap off.
	_library[&"intro_on"] = _tone(520.0, 140.0, 0.32, Wave.NOISE, 0.2, 0.5)
	_library[&"intro_hit"] = _tone(150.0, 40.0, 0.3, Wave.SINE, 0.55, 0.3)
	_library[&"intro_off"] = _tone(1700.0, 160.0, 0.2, Wave.SINE, 0.16, 0.45)


## [param wav] set to loop over its whole length (the import leaves it one-shot).
static func looped_wav(wav: AudioStreamWAV) -> AudioStreamWAV:
	if wav == null:
		return null
	var frames := int(round(wav.get_length() * float(wav.mix_rate)))
	if frames > 0:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = frames
	return wav


## Registers the first clip found at [param base] + one of [constant
## CLIP_EXTENSIONS] over a synthesised placeholder; none keeps the placeholder.
func _register_clip(id: StringName, base: String, bus: StringName) -> void:
	for ext: String in CLIP_EXTENSIONS:
		if ResourceLoader.exists(base + ext):
			register(id, load(base + ext) as AudioStream, bus)
			return


func _tone(freq_start: float, freq_end: float, duration: float, wave: Wave,
		volume: float, decay: float) -> AudioStreamWAV:
	var count := int(MIX_RATE * duration)
	var data := PackedByteArray()
	data.resize(count * 2)
	var phase := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = int(freq_start * 31.0 + duration * 977.0)

	for i in count:
		var t := float(i) / float(count)
		var freq: float = lerpf(freq_start, freq_end, t)
		phase += TAU * freq / float(MIX_RATE)
		var s := 0.0
		match wave:
			Wave.SINE:
				s = sin(phase)
			Wave.SQUARE:
				s = 1.0 if sin(phase) >= 0.0 else -1.0
			Wave.SAW:
				s = fmod(phase, TAU) / PI - 1.0
			Wave.NOISE:
				s = rng.randf_range(-1.0, 1.0)
		# Short attack removes the click, exponential decay does the rest.
		var attack: float = minf(t / 0.06, 1.0)
		var env: float = attack * pow(1.0 - t, maxf(decay, 0.05) * 8.0)
		data.encode_s16(i * 2, int(clampf(s * env * volume, -1.0, 1.0) * 32767.0))

	return _wrap(data)


func _arp(freqs: Array, step: float, wave: Wave, volume: float) -> AudioStreamWAV:
	var per := int(MIX_RATE * step)
	var count := per * freqs.size()
	var data := PackedByteArray()
	data.resize(count * 2)
	var phase := 0.0

	for n in freqs.size():
		var freq: float = freqs[n]
		for i in per:
			var t := float(i) / float(per)
			phase += TAU * freq / float(MIX_RATE)
			var s := sin(phase) if wave == Wave.SINE else (1.0 if sin(phase) >= 0.0 else -1.0)
			var attack: float = minf(t / 0.1, 1.0)
			var env: float = attack * pow(1.0 - t, 2.0)
			data.encode_s16((n * per + i) * 2, int(clampf(s * env * volume, -1.0, 1.0) * 32767.0))

	return _wrap(data)


## Placeholder phone dial: seven keypad tones (two-tone DTMF), then one
## ringback burst (440 + 480 Hz). About two seconds, the length of a job call.
func _dial() -> AudioStreamWAV:
	const ROWS := [697.0, 770.0, 852.0, 941.0]
	const COLS := [1209.0, 1336.0, 1477.0]
	var keys := [[1, 2], [0, 0], [2, 1], [1, 1], [3, 1], [0, 2], [2, 0]]
	var key_len := int(MIX_RATE * 0.085)
	var gap_len := int(MIX_RATE * 0.045)
	var pause_len := int(MIX_RATE * 0.12)
	var ring_len := int(MIX_RATE * 0.9)
	var total := keys.size() * (key_len + gap_len) + pause_len + ring_len
	var data := PackedByteArray()
	data.resize(total * 2)
	var at := 0
	for key: Array in keys:
		var f1: float = ROWS[key[0]]
		var f2: float = COLS[key[1]]
		for i in key_len:
			var t := float(i) / MIX_RATE
			var env := minf(float(i) / 60.0, 1.0) * minf(float(key_len - i) / 60.0, 1.0)
			var v := (sin(TAU * f1 * t) + sin(TAU * f2 * t)) * 0.5 * env * 0.22
			data.encode_s16(at * 2, int(clampf(v, -1.0, 1.0) * 32767.0))
			at += 1
		at += gap_len
	at += pause_len
	for i in ring_len:
		var t := float(i) / MIX_RATE
		var env := minf(float(i) / 200.0, 1.0) * minf(float(ring_len - i) / 400.0, 1.0)
		var v := (sin(TAU * 440.0 * t) + sin(TAU * 480.0 * t)) * 0.5 * env * 0.2
		data.encode_s16(at * 2, int(clampf(v, -1.0, 1.0) * 32767.0))
		at += 1
	return _wrap(data)


## Placeholder printer print: a feed roller click, a paper rasp under it,
## and the bill dropping out with a second click. About 0.3 s.
func _printer_print() -> AudioStreamWAV:
	var count := int(MIX_RATE * 0.3)
	var data := PackedByteArray()
	data.resize(count * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7071
	var smooth := 0.0
	for i in count:
		var t := float(i) / MIX_RATE
		var v := 0.0
		# Clicks at 0 and 0.22 s: a square blip falling 420 -> 260 Hz.
		for at: float in [0.0, 0.22]:
			var k := t - at
			if k >= 0.0 and k < 0.03:
				var f := lerpf(420.0, 260.0, k / 0.03)
				v += (1.0 if sin(TAU * f * k) >= 0.0 else -1.0) * pow(1.0 - k / 0.03, 2.0) * 0.16
		# The rasp: low-passed noise swelling 0.02 -> 0.24 s, with a roller buzz.
		smooth = lerpf(smooth, rng.randf_range(-1.0, 1.0), 0.35)
		var swell := clampf((t - 0.02) / 0.05, 0.0, 1.0) * clampf((0.24 - t) / 0.08, 0.0, 1.0)
		v += (smooth * 0.5 + sin(TAU * 95.0 * t) * 0.12) * swell * 0.3
		data.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 32767.0))
	return _wrap(data)


## Placeholder sprinkler spray: a soft hiss of high noise swelling in and out
## over 0.8 s, with a faint patter.
func _water_spray() -> AudioStreamWAV:
	var count := int(MIX_RATE * 0.8)
	var data := PackedByteArray()
	data.resize(count * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 8181
	var last := 0.0
	for i in count:
		var t := float(i) / float(count)
		var white := rng.randf_range(-1.0, 1.0)
		# High-passed: the hiss of water, not a rumble.
		var hiss := white - last * 0.92
		last = white
		var swell := clampf(t / 0.15, 0.0, 1.0) * clampf((1.0 - t) / 0.35, 0.0, 1.0)
		var patter := 1.0 if rng.randf() < 0.004 else 0.0
		var v := (hiss * 0.16 + patter * 0.25) * swell
		data.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 32767.0))
	return _wrap(data)


func _wrap(data: PackedByteArray) -> AudioStreamWAV:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = MIX_RATE
	stream.stereo = false
	stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
	stream.data = data
	return stream
