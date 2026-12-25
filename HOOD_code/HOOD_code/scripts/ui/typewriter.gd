class_name Typewriter
extends RefCounted

## Shared letter-by-letter reveal used by NPC dialogue, phone calls and the
## tutorial.

const DEFAULT_SPEED := 42.0
## Type click: random pitch range and level (UI bus, one voice, see
## [method Sfx.play_ui_mono]).
const CLICK_PITCH_MIN := 0.88
const CLICK_PITCH_MAX := 1.14
const CLICK_DB := -15.0
## The dialogue / phone call click ([code]Sfx[/code] id).
const DIALOGUE_CLICK := &"dialogue_type"

var speed: float = DEFAULT_SPEED
var full_text: String = ""
var revealed: float = 0.0
## Sfx id clicked as letters type out; empty stays silent. At most one click
## per tick, only when a letter or digit appeared; [method skip] is silent.
var click_sound: StringName = &""
## Clicks played since [method start] (smoke).
var clicks: int = 0


func _init(click: StringName = &"") -> void:
	click_sound = click


## [param text] types out in the player's language: the whole line
## translates first ([method Loc.text]), since a half-typed line can't match.
func start(text: String) -> void:
	full_text = Loc.text(text)
	revealed = 0.0
	clicks = 0


func skip() -> void:
	revealed = float(full_text.length())


func is_done() -> bool:
	return int(revealed) >= full_text.length()


func tick(delta: float) -> String:
	var before := mini(int(revealed), full_text.length())
	if not is_done():
		revealed += delta * speed
	var chars := mini(int(revealed), full_text.length())
	if chars > before and click_sound != &"" \
			and has_click_char(full_text.substr(before, chars - before)):
		clicks += 1
		Sfx.play_ui_mono(click_sound, CLICK_DB, randf_range(CLICK_PITCH_MIN, CLICK_PITCH_MAX))
	return full_text.substr(0, chars)


## True when [param text] holds a letter or digit (spaces and punctuation
## type out silently).
static func has_click_char(text: String) -> bool:
	for c in text:
		if c.to_upper() != c.to_lower() or c.is_valid_int():
			return true
	return false
