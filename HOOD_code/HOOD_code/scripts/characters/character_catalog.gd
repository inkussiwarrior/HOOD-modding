class_name CharacterCatalog
extends RefCounted

## Names, stats and blurbs for every GLB in `assets/Characters/`.
## Unknown files still appear: we title-case the filename and give them
## average stats. Add an entry here when you want a proper write-up.

const STAT_MAX := 10

const PROFILES := {
	"basecharacterpsx": {
		"display_name": "The Regular",
		"blurb": "Plain clothes, average build.",
		"looks": 5,
		"brains": 5,
		"grit": 5,
	},
	"africanshortsguy": {
		"display_name": "Shorts Guy",
		"blurb": "Tall, shorts.",
		"looks": 7,
		"brains": 3,
		"grit": 6,
	},
	"jacketguy": {
		"display_name": "Jacket",
		"blurb": "Heavy jacket.",
		"looks": 6,
		"brains": 4,
		"grit": 5,
	},
	"tomboygirl": {
		"display_name": "Tomboy",
		"blurb": "Short hair, work clothes.",
		"looks": 6,
		"brains": 7,
		"grit": 8,
	},
	"whiteguy": {
		"display_name": "Pretty Boy",
		"blurb": "Handsome, light build.",
		"looks": 9,
		"brains": 2,
		"grit": 4,
	},
	"cyanshirtguy": {
		"display_name": "Cyan Shirt",
		"blurb": "Cyan shirt.",
		"looks": 5,
		"brains": 6,
		"grit": 5,
	},
	"asiangirl": {
		"display_name": "Asian Girl",
		"blurb": "Dark hair, light jacket.",
		"looks": 8,
		"brains": 7,
		"grit": 4,
	},
	"asianguy": {
		"display_name": "Asian Guy",
		"blurb": "Collared shirt.",
		"looks": 7,
		"brains": 6,
		"grit": 5,
	},
	"jackedguy": {
		"display_name": "Jacked Guy",
		"blurb": "Heavy muscle.",
		"looks": 6,
		"brains": 3,
		"grit": 9,
	},
	"yellowshirtguy": {
		"display_name": "Yellow Shirt",
		"blurb": "Bright yellow shirt.",
		"looks": 6,
		"brains": 5,
		"grit": 5,
	},
	"africanhappyguy": {
		"display_name": "Happy Guy",
		"blurb": "Big grin, blue shirt, plaid shorts.",
		"looks": 7,
		"brains": 5,
		"grit": 5,
	},
	"asianwhitegirl": {
		"display_name": "Crop Top",
		"blurb": "Yellow crop top, cargo shorts.",
		"looks": 8,
		"brains": 6,
		"grit": 4,
	},
	"gothgirl": {
		"display_name": "Goth",
		"blurb": "Black leather, fishnets.",
		"looks": 7,
		"brains": 7,
		"grit": 6,
	},
	"whiteguytwo": {
		"display_name": "Curly",
		"blurb": "Curly hair, white tee, jeans.",
		"looks": 5,
		"brains": 5,
		"grit": 6,
	},
	"harbourguy": {
		"display_name": "Harbour Boy",
		"blurb": "Harbour Boys jacket.",
		"looks": 5,
		"brains": 4,
		"grit": 7,
	},
	"whiteguywhiteshirt": {
		"display_name": "White Shirt",
		"blurb": "White shirt.",
		"looks": 8,
		"brains": 3,
		"grit": 4,
	},
	"cop_base": {
		"display_name": "Ex-Cop",
		"blurb": "Police cut, off duty.",
		"looks": 4,
		"brains": 5,
		"grit": 8,
	},
}


static func should_pick() -> bool:
	if not SaveGame.enabled:
		return false
	var player := UIManager.local_player as Player if UIManager != null else null
	if player != null:
		return player.body_model.is_empty()
	if WorldRuntime.current != null and WorldRuntime.current.needs_local_character():
		return true
	if Net != null and not Net.is_server():
		# The host decides and RPCs [method WorldRuntime.needs_local_character].
		return false
	return SaveGame.player_body_model(GameConfig.ensure_account_id()).is_empty()


static func is_valid_path(path: String) -> bool:
	if path.is_empty():
		return false
	for entry: String in CharacterVisual.model_paths():
		if entry == path:
			return true
	return false


static func entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for path: String in CharacterVisual.playable_model_paths():
		out.append(profile_for(path))
	return out


static func profile_for(path: String) -> Dictionary:
	var stem := path.get_file().get_basename()
	var key := stem.to_lower()
	var data: Dictionary = PROFILES.get(key, {})
	if data.is_empty():
		data = {
			"display_name": _pretty(stem),
			"blurb": "Another face on the estate.",
			"looks": 5,
			"brains": 5,
			"grit": 5,
		}
	return {
		"id": key,
		"path": path,
		"display_name": String(data.get("display_name", _pretty(stem))),
		"blurb": String(data.get("blurb", "")),
		"looks": clampi(int(data.get("looks", 5)), 0, STAT_MAX),
		"brains": clampi(int(data.get("brains", 5)), 0, STAT_MAX),
		"grit": clampi(int(data.get("grit", 5)), 0, STAT_MAX),
	}


static func _pretty(stem: String) -> String:
	var spaced := stem.replace("_", " ").replace("-", " ")
	var out := ""
	for i in spaced.length():
		var ch := spaced[i]
		if i > 0 and _is_upper(ch) and spaced[i - 1] != " " and not _is_upper(spaced[i - 1]):
			out += " "
		out += ch
	return out.replace(" PSX", "").strip_edges()


static func _is_upper(ch: String) -> bool:
	return ch >= "A" and ch <= "Z"
