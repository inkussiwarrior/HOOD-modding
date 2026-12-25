class_name Difficulty
extends RefCounted

## The session's difficulty: what a player loses when they die, whatever
## killed them (cops, crews, NPCs, other players, falls, cars, blasts, the
## river). Host-owned and saved with the world ([member GameState.difficulty],
## `household.difficulty`); [method Inventory.apply_death_loss] applies it.
## Lost things go where every death sends them: gone from the bag.
##
##   EASY    nothing is lost
##   MEDIUM  cash and contraband ([method ItemDB.is_contraband], the cops'
##           rule: guns, rounds, printers, anything marked illegal)
##   HARD    the whole bag, cash included
##
## Worn pieces are never part of it (death keeps the outfit).

enum Level { EASY, MEDIUM, HARD }

## Old saves and new games start here: before the setting every death except
## the cops' (contraband and a cut of the cash) and the river's (nothing)
## took the whole bag, so HARD changes the least.
const DEFAULT := Level.HARD
## The level a NEW save is offered first (NEW SAVE / HOST SESSION pick).
const NEW_GAME_DEFAULT := Level.MEDIUM

const ROWS: Array[Dictionary] = [
	{"id": "easy", "name": "Easy", "hint": "Die and keep everything."},
	{"id": "medium", "name": "Medium", "hint": "Die and lose your cash and anything illegal."},
	{"id": "hard", "name": "Hard", "hint": "Die and lose your whole bag, cash included."},
]
## Button text, one per level. Buttons showing them set
## `translation_context` to [constant CONTEXT] (MEDIUM is not the graphics one).
const LABELS: Array[String] = ["EASY", "MEDIUM", "HARD"]  # MSGCTXT: difficulty
const CONTEXT := &"difficulty"


static func clamp_level(level: int) -> int:
	return clampi(level, Level.EASY, Level.HARD)


## Save / sync id: "easy", "medium" or "hard".
static func id_of(level: int) -> String:
	return String(ROWS[clamp_level(level)]["id"])


## [param id] as saved; anything else (a missing key, a typo) is [param fallback].
static func from_id(id: Variant, fallback: int = DEFAULT) -> int:
	var key := String(id).strip_edges().to_lower() if id is String or id is StringName else ""
	for i in ROWS.size():
		if String(ROWS[i]["id"]) == key:
			return i
	return fallback


## "EASY" / "MEDIUM" / "HARD" for buttons.
static func label_of(level: int) -> String:
	return LABELS[clamp_level(level)]


## "Easy" / "Medium" / "Hard" inside a line.
static func name_of(level: int) -> String:
	return String(ROWS[clamp_level(level)]["name"])


## One line on what a death costs at [param level].
static func hint_of(level: int) -> String:
	return String(ROWS[clamp_level(level)]["hint"])


## `--difficulty=easy|medium|hard` on the command line (autostart, smoke,
## capture), else -1.
static func from_cmdline() -> int:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--difficulty="):
			return from_id(arg.get_slice("=", 1), -1)
	return -1
