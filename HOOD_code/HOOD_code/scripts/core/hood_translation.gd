class_name HoodTranslation
extends Translation

## The game's translation for one language: the language's `.po` file
## ([member base]) plus a matcher for text the code builds at run time.
##
## Godot translates a Label's whole text ([method Object.atr]), so a line the
## code formats ("Go see Tino to get paid") would never match its template
## ("Go see %s to get paid"). This class tries, in order: the exact text; the
## most specific of: an ALL CAPS text through its mixed-case msgid (code that
## calls [method String.to_upper]; the translation in the language's own
## capitals, [method Loc.upper]), every translated msgid with placeholders as
## a pattern over the whole line (its own punctuation included, so "Tank 45%."
## finds "Tank %d%%." and a translation can end in its own full stop), and the
## same for the line inside decoration the code added ("✓  ", "> ", spaces, a
## trailing "..."; the decoration stays); then a counted name ("Lockpick x3",
## "2x Canned Beans");
## then a name with a word in brackets ("Marta (Dispatcher)"); last, parts the
## code set apart with two or more spaces ("HOST  ·  LAN", "Bring the boards
## 2/5"), each on its own. A template match fills the translated template
## with the original arguments (each [code]%s[/code] argument translated on
## its own, so item names and places follow too). A `{name}` token that code
## fills with [method String.format] ("Pay rent  {rent}") matches like a
## [code]%s[/code] and fills the translation's token of the same name, so
## translators may move tokens.
## Results are cached per text.
##
## Most specific: the template with the most literal characters wins ("Buy %s
## level %d first." over "Buy %s"); on a tie, one whose [code]%s%s[/code] pair
## splits inside a word loses, then more placeholders win ("Search %s%s" when
## its second part is a "  [key] Drag" column), then the msgid's sort order,
## so the pick never depends on the `.po` order. An exact msgid inside
## decoration counts its whole length; on a tie the line without its
## decoration wins, so a leading [code]%s[/code] never swallows "✓  ".
## Except when that pick left a [code]%s[/code] argument in English: then
## the same template on the whole line gets its turn ("Go on then. %s" with
## a whole sentence after it, full stop and all, as its argument).
##
## Plurals: code that sends or saves a counted line builds the English form
## ([method Loc.plural]); a template made from either English form fills the
## language's own form for the count (the line's first [code]%d[/code]).
## A context lookup ([code]msgctxt[/code]: a node's [member
## Control.translation_context], [method Loc.text] with a context) that has no
## translation (missing, empty or fuzzy) falls back to the plain msgid, so a
## node with a context still translates its other lines.
##
## Reply tags ("[ROB 45%]", "[EXTORT] You pay the Kastel now", "[DONE] %s")
## come first: the word in square brackets translates through msgctxt
## [constant TAG_CONTEXT] (a percentage after it stays), the line after it on
## its own ([method _tagged]). Keycaps ("[E] Open") have no such entry, so
## they never match here.
##
## Because the matching runs on the receiving screen, servers and saves keep
## plain English and every player reads their own language. [Loc] installs one
## of these per `.po` file; English has none (no lookups at all).

const CACHE_MAX := 4096
## A template needs at least this many letters outside its placeholders, so
## "%s %s", "%s: %s" or "%s to %s" never swallow unrelated text. One with a
## number placeholder ([code]%d[/code], [code]%f[/code]...) only needs
## [constant MIN_NUMBER_TEMPLATE_LETTERS]: the digits pin it down ("%d%% to %s").
const MIN_TEMPLATE_LETTERS := 3
const MIN_NUMBER_TEMPLATE_LETTERS := 2
## Godot's `%` spec ([method spec_regex]).
const SPEC_PATTERN := "%(%|[-+0]*(?:\\*|\\d+)?(?:\\.(?:\\*|\\d+))?([scdoxXfv]))"  # NO_TRANSLATE
## A `{name}` token the code fills with [method String.format] ("Pay rent
## {rent}", "Shots fired near {street}"): matched like a %s, filled by name.
## msgctxt of a reply tag in square brackets ([method _tagged]).
const TAG_CONTEXT := &"bracket tag"
const TOKEN_PATTERN := "\\{([A-Za-z_]\\w*)\\}"  # NO_TRANSLATE

## The `.po` translation this wraps.
var base: Translation
## English msgid -> msgid_plural of every plural entry (the loaded
## [Translation] keeps only the msgid). Read from [member base]'s `.po` file
## on first use when empty ([method read_plurals]).
var plurals: Dictionary = {}

var _built := false
## Each: {rx: RegEx, rx_upper: RegEx, dst: Array (pieces), score: int (literal
## characters), specs: int, pairs: Array (capture numbers followed by another
## %s capture), head: String, anchor: String, src: String}
var _templates: Array[Dictionary] = []
## First two letters of a template's leading literal -> its templates, most
## specific first ([method _ranks_before]).
var _by_head: Dictionary = {}
## The same keyed by the upper-cased head (ALL CAPS lines).
var _by_head_upper: Dictionary = {}
## Templates that open with a placeholder, most specific first.
var _wild: Array[Dictionary] = []
## msgid.to_upper() -> msgid.
var _upper: Dictionary = {}
var _cache: Dictionary = {}

static var _letter_rx: RegEx
static var _spec_rx: RegEx
static var _part_rx: RegEx
static var _count_rx: RegEx
static var _lead_count_rx: RegEx
static var _paren_rx: RegEx
static var _decor_rx: RegEx
static var _gap_rx: RegEx
static var _word_rx: RegEx
static var _tag_rx: RegEx


static func wrap(po: Translation) -> HoodTranslation:
	var t := HoodTranslation.new()
	t.base = po
	t.locale = po.locale
	return t


## Forgets the patterns and cached lines (after [member base] changed).
func refresh() -> void:
	_built = false
	_templates.clear()
	_by_head.clear()
	_by_head_upper.clear()
	_wild.clear()
	_upper.clear()
	_cache.clear()


func _get_message(src_message: StringName, context: StringName) -> StringName:
	if base == null:
		return &""
	var hit := base.get_message(src_message, context)
	if hit != &"":
		return hit
	if context != &"":
		hit = base.get_message(src_message)
		if hit != &"":
			return hit
	return _smart(String(src_message))


func _get_plural_message(src_message: StringName, src_plural_message: StringName, n: int,
		context: StringName) -> StringName:
	if base == null:
		return &""
	var hit := base.get_plural_message(src_message, src_plural_message, n, context)
	if hit == &"" and context != &"":
		hit = base.get_plural_message(src_message, src_plural_message, n)
	return hit


## msgid -> msgid_plural of the plural entries in the `.po` file at
## [param path] ({} when it can't be read).
static func read_plurals(path: String) -> Dictionary:
	var out := {}
	if not path.ends_with(".po"):
		return out
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return out
	var rx := RegEx.create_from_string(
		r'(?m)^msgid "((?:[^"\\]|\\.)*)"\r?\nmsgid_plural "((?:[^"\\]|\\.)*)"')
	for m: RegExMatch in rx.search_all(text):
		out[m.get_string(1).c_unescape()] = m.get_string(2).c_unescape()
	return out


## The translation of [param text] when one of the fallbacks matches, else "".
func _smart(text: String) -> StringName:
	if text.length() < 2:
		return &""
	var cached: Variant = _cache.get(text)
	if cached != null:
		return cached
	var out := StringName(_match(text, 0))
	if _cache.size() >= CACHE_MAX:
		_cache.clear()
	_cache[text] = out
	return out


func _match(text: String, depth: int) -> String:
	if _letter_rx == null:
		_letter_rx = RegEx.create_from_string("\\p{L}")
	if _letter_rx.search(text) == null:
		return ""
	if not _built:
		_build()
	if depth == 0 and text.begins_with("["):
		var tagged := _tagged(text, depth)
		if not tagged.is_empty():
			return tagged
	# Decoration the code put around a line ("✓  ", "> ", "  ", "..."): the
	# line inside translates, the decoration stays. Candidates: the line
	# inside, the line without its lead (its own punctuation kept: "✓  Lockpick
	# unlocked." finds "%s unlocked."), the whole line; a later one wins only
	# when it is more specific (a leading %s never swallows "✓  ").
	if _decor_rx == null:
		_decor_rx = RegEx.create_from_string("(?s)^([\\s•·✓✔✗×>»«|*~–—-]*)(.*?)([\\s.…:!?·|]*)$")
	var decor := _decor_rx.search(text)
	var best: Dictionary = {}
	var inside := ""
	var lead := ""
	var trail := ""
	if decor != null and (decor.get_string(1) != "" or decor.get_string(3) != "") \
			and decor.get_string(2).length() >= 2:
		inside = decor.get_string(2)
		lead = decor.get_string(1)
		trail = decor.get_string(3)
		var inner := _scored(inside, depth)
		if not inner.is_empty():
			best = {"out": lead + String(inner["out"]) + trail, "score": inner["score"],
				"raw": int(inner.get("raw", 0))}
		if not lead.is_empty() and not trail.is_empty():
			var kept := _scored(inside + trail, depth, _floor_of(best))
			if not kept.is_empty() and (best.is_empty() or _beats(kept, best)):
				best = {"out": lead + String(kept["out"]), "score": kept["score"],
					"raw": int(kept.get("raw", 0))}
	# The trail is cut off the argument too: "Go on then. %s" over "Go on then.
	# Piece and rounds, from the counter." reads "Piece and rounds, from the
	# counter" without its full stop, which no msgid has. A pick that left an
	# argument in English lets the whole line try the same templates again.
	var full := _best(text, depth, _floor_of(best))
	# A one-placeholder template with no column gap of its own that swallowed
	# one ("Collect %s" over "Collect trash bags from the street  0/9"): the
	# columns translate part by part instead ("Search %s%s" splits at the gap
	# itself). The same when any template's argument swallowed a gap inside
	# it ("%s cash + %s card" over "Buy Items [$120]  ·  $20 cash + $100 card":
	# "Buy Items [%s]" and the split each translate).
	if depth == 0 and best.is_empty() and text.strip_edges().contains("  ") \
			and (bool(full.get("arg_gap", false)) or (int(full.get("specs", 0)) == 1
				and not String(full["src"]).contains("  "))):
		var cols := _match_columns(text)
		if not cols.is_empty():
			return cols
	if not full.is_empty() and (best.is_empty() or _beats(full, best)):
		best = full
	if not best.is_empty():
		return best["out"]
	if not inside.is_empty():
		var named := _counted(inside, depth)
		if not named.is_empty():
			return lead + named + trail
	var whole := _counted(text, depth)
	if whole.is_empty():
		whole = _bracketed(text, depth)
	if whole.is_empty() and depth == 0:
		whole = _match_columns(text)
	return whole


## The fewest literal characters a later candidate of [method _match] needs
## to replace [param best]: more than it has, or as many when [param best]
## left a [code]%s[/code] argument in English (its `raw` count).
static func _floor_of(best: Dictionary) -> int:
	if best.is_empty():
		return 0
	return int(best["score"]) + (0 if int(best.get("raw", 0)) > 0 else 1)


## True when candidate [param a] replaces [param b]: more specific, or as
## specific with fewer arguments left in English.
static func _beats(a: Dictionary, b: Dictionary) -> bool:
	if int(a["score"]) != int(b["score"]):
		return int(a["score"]) > int(b["score"])
	return int(a.get("raw", 0)) < int(b.get("raw", 0))


## "[ROB 45%]", "[EXTORT] You pay the Kastel now": a reply tag in square
## brackets translates through msgctxt [constant TAG_CONTEXT] (the odds after
## it stay), the line after it on its own (kept English when it has no
## translation). "" when the tag has no translation (keycaps, "[-] 3 jars").
func _tagged(text: String, depth: int) -> String:
	if _tag_rx == null:
		_tag_rx = RegEx.create_from_string(
			"^\\[([^\\[\\]0-9%]*[^\\[\\]0-9%\\s])(\\s+[0-9]+%)?\\](?:(\\s+)(\\S.*))?$")
	var m := _tag_rx.search(text)
	if m == null:
		return ""
	var tag := String(base.get_message(StringName(m.get_string(1)), TAG_CONTEXT))
	if tag.is_empty():
		return ""
	var out := "[%s%s]" % [tag, m.get_string(2)]
	var rest := m.get_string(4)
	if rest.is_empty():
		return out
	var done := _arg(rest, depth)
	return out + m.get_string(3) + (rest if done.is_empty() else done)


## "Marta (Dispatcher)": the name and the word in brackets each translate on
## their own, the brackets stay. "" when neither did.
func _bracketed(core: String, depth: int) -> String:
	if _paren_rx == null:
		_paren_rx = RegEx.create_from_string("^(.+?) \\(([^()]+)\\)$")
	var m := _paren_rx.search(core)
	if m == null:
		return ""
	var head := _arg(m.get_string(1), depth)
	var tail := _arg(m.get_string(2), depth)
	if head.is_empty() and tail.is_empty():
		return ""
	return "%s (%s)" % [m.get_string(1) if head.is_empty() else head,
		m.get_string(2) if tail.is_empty() else tail]


## Parts the code set apart with two or more spaces ("HOST  ·  LAN",
## "Bring the boards  2/5", "Building    +2 queued"): each part translates on
## its own, the gaps stay. "" when no part did.
func _match_columns(text: String) -> String:
	if _gap_rx == null:
		_gap_rx = RegEx.create_from_string("\\s{2,}(?:[·|•>/-]\\s+)?")
	var gaps := _gap_rx.search_all(text)
	if gaps.is_empty():
		return ""
	var out := ""
	var at := 0
	var any := false
	for gap: RegExMatch in gaps:
		var part := text.substr(at, gap.get_start() - at)
		var done := _arg(part, 0) if part.length() >= 2 else ""
		any = any or not done.is_empty()
		out += (part if done.is_empty() else done) + gap.get_string()
		at = gap.get_end()
	var last := text.substr(at)
	var tail := _arg(last, 0) if last.length() >= 2 else ""
	any = any or not tail.is_empty()
	out += last if tail.is_empty() else tail
	return out if any else ""


## The most specific translation of [param core] as a whole: its ALL CAPS
## msgid, else the best template ([method _match_templates]).
## {out: String, score: int} or {} when nothing matched (templates under
## [param at_least] literal characters aren't tried).
func _best(core: String, depth: int, at_least := 0) -> Dictionary:
	var upper := core == core.to_upper() and core != core.to_lower()
	if upper:
		var src: Variant = _upper.get(core)
		if src != null:
			var hit := String(base.get_message(StringName(src)))
			if not hit.is_empty():
				return {"out": Loc.upper(hit, locale, String(src)), "score": core.length()}
	if depth > 1:
		return {}
	# A counted item whose name is a msgid of its own ("Lockpick x3") beats a
	# template that would read the count as its argument ("Lockpick %s", the
	# door prompt).
	var named := _counted_exact(core)
	if not named.is_empty():
		return {"out": named, "score": core.length()}
	return _match_templates(core, upper, depth, at_least)


## [method _counted] when the name is an exact msgid, else "". A ", " list
## of such counted names ("Lockpick x3, Pistol x1") goes item by item, so a
## verb template that opens with the first name ("Lockpick %s") never reads
## the rest of the list as its object.
func _counted_exact(core: String) -> String:
	if _count_rx == null:
		_counted("", 0)
	if core.contains(", "):
		var items := PackedStringArray()
		for part: String in core.split(", "):
			var one := _counted_exact(part)
			if one.is_empty():
				return ""
			items.append(one)
		return ", ".join(items)
	var counted := _count_rx.search(core)
	if counted != null:
		var hit := String(base.get_message(StringName(counted.get_string(1))))
		return "" if hit.is_empty() else "%s x%s" % [hit, counted.get_string(2)]
	var lead := _lead_count_rx.search(core)
	if lead != null:
		var item := String(base.get_message(StringName(lead.get_string(2))))
		return "" if item.is_empty() else "%sx %s" % [lead.get_string(1), item]
	return ""


## [param core]'s exact msgid (scored by its whole length), else [method _best].
func _scored(core: String, depth: int, at_least := 0) -> Dictionary:
	var hit := String(base.get_message(StringName(core)))
	if not hit.is_empty():
		return {"out": hit, "score": core.length()}
	return _best(core, depth, at_least)


## "Lockpick x3" or "2x Canned Beans" (basket, delivery and sales rows): the
## name translates, the count stays. "" when it didn't.
func _counted(core: String, depth: int) -> String:
	if _count_rx == null:
		_count_rx = RegEx.create_from_string("^(.+?) x([0-9]+)$")
		_lead_count_rx = RegEx.create_from_string("^([0-9]+)x (.+)$")
	var counted := _count_rx.search(core)
	if counted != null:
		var named := _arg(counted.get_string(1), depth)
		return "" if named.is_empty() else "%s x%s" % [named, counted.get_string(2)]
	var lead := _lead_count_rx.search(core)
	if lead == null:
		return ""
	var item := _arg(lead.get_string(2), depth)
	return "" if item.is_empty() else "%sx %s" % [lead.get_string(1), item]


func _match_templates(core: String, upper: bool, depth: int, at_least := 0) -> Dictionary:
	var head := core.substr(0, 2)
	var pick := _pick(core, [_by_head.get(head, []), _wild], false, at_least)
	if pick.is_empty() and upper:
		pick = _pick(core, [_by_head_upper.get(head, []), _wild], true, at_least)
	if pick.is_empty():
		return {}
	var row: Dictionary = pick["row"]
	var stats := {"raw": 0}
	var out := _fill(row, pick["m"], depth, stats)
	if out.is_empty():
		return {}
	# An argument with a two-space column gap inside it (not just leading).
	var m: RegExMatch = pick["m"]
	var arg_gap := false
	for i in range(1, m.get_group_count() + 1):
		arg_gap = arg_gap or m.get_string(i).strip_edges().contains("  ")
	return {"out": Loc.upper(out, locale, core) if bool(pick["upper"]) else out, "score": int(row["score"]),
		"src": String(row["src"]), "specs": int(row["specs"]), "arg_gap": arg_gap, "raw": int(stats["raw"])}


## The most specific template of [param lists] (each sorted most specific
## first) that matches [param text], with at least [param at_least] literal
## characters: {row, m: RegExMatch, upper} or {}.
func _pick(text: String, lists: Array, upper: bool, at_least := 0) -> Dictionary:
	var best: Dictionary = {}
	var best_m: RegExMatch = null
	var best_clean := false
	for list: Array in lists:
		for row: Dictionary in list:
			if int(row["score"]) < (at_least if best.is_empty() else int(best["score"])):
				break
			if not upper and not String(row["anchor"]).is_empty() and not text.contains(String(row["anchor"])):
				continue
			var rx: RegEx = row["rx_upper"] if upper else row["rx"]
			var m := rx.search(text)
			if m == null:
				continue
			var clean := _clean_split(row, m)
			if best.is_empty() or int(row["score"]) > int(best["score"]) \
					or (clean and not best_clean) \
					or (clean == best_clean and _ranks_before(row, best)):
				best = row
				best_m = m
				best_clean = clean
	if best.is_empty():
		return {}
	return {"row": best, "m": best_m, "upper": upper}


## False when a [code]%s%s[/code] pair of [param row] split [param m] inside a
## word ("Search %s%s" on "Search Tino": "T" + "ino").
func _clean_split(row: Dictionary, m: RegExMatch) -> bool:
	if _word_rx == null:
		_word_rx = RegEx.create_from_string("^[\\p{L}\\p{N}]$")
	for at: int in row["pairs"]:
		if _word_rx.search(m.get_string(at).right(1)) != null \
				and _word_rx.search(m.get_string(at + 1).left(1)) != null:
			return false
	return true


## Order of templates by how specific they are: more literal characters, then
## more placeholders, then the msgid.
static func _ranks_before(a: Dictionary, b: Dictionary) -> bool:
	if int(a["score"]) != int(b["score"]):
		return int(a["score"]) > int(b["score"])
	if int(a["specs"]) != int(b["specs"]):
		return int(a["specs"]) > int(b["specs"])
	return String(a["src"]) < String(b["src"])


## [param row]'s translation filled from [param m] ("" when the language's
## plural form is missing). [param stats]' `raw` counts the [code]%s[/code]
## arguments with letters that found no translation (they stay English).
func _fill(row: Dictionary, m: RegExMatch, depth: int, stats: Dictionary) -> String:
	var dst: Array = row["dst"]
	if row.has("plural"):
		dst = _plural_dst(row, m)
		if dst.is_empty():
			return ""
	var out := ""
	var arg := 1
	# Plural forms keep the source's order; a plain row may move {tokens}.
	var fill_from: Array = [] if row.has("plural") else row.get("fill_from", [])
	for piece: Variant in dst:
		if piece is String:
			out += piece
			continue
		var kind: String = piece["kind"]
		var value := m.get_string(int(fill_from[arg - 1]) if arg - 1 < fill_from.size() else arg)
		arg += 1
		if kind == "s":
			var t := _arg(value, depth)
			if not t.is_empty():
				value = t
			elif _letter_rx.search(value) != null:
				stats["raw"] = int(stats["raw"]) + 1
		out += value
	return out


## The translated pieces of plural [param row] for the count in [param m]
## (the line's first %d; without one, 1 for the singular English, else 2).
## [] when the language's form is missing or its placeholders differ.
func _plural_dst(row: Dictionary, m: RegExMatch) -> Array:
	var at := int(row["count_at"])
	var n := 1 if bool(row["one"]) else 2
	if at >= 0:
		n = m.get_string(at + 1).strip_edges().to_int()
	var forms: PackedStringArray = row["plural"]
	var form := String(base.get_plural_message(StringName(forms[0]), StringName(forms[1]), n))
	if form.is_empty():
		return []
	var parts := _split(form)
	var specs := 0
	for p: Variant in parts:
		if p is Dictionary:
			specs += 1
	return parts if specs == int(row["specs"]) else []


## A %s argument (or a counted name) on its own: exact, then each item of a
## ", " list, then the fallbacks one level down. "" when nothing matched.
## Code that lower-cases a name ("Meet Benny the dispatcher", "raw steak")
## still finds its capitalised msgid ("Dispatcher", "Raw Steak").
func _arg(value: String, depth: int) -> String:
	var t := String(base.get_message(StringName(value)))
	if t.is_empty() and value.length() >= 2 and value[0] != value[0].to_upper():
		t = String(base.get_message(StringName(value[0].to_upper() + value.substr(1))))
		if t.is_empty():
			t = String(base.get_message(StringName(value.capitalize())))
	if not t.is_empty() or depth > 0 or value.length() < 2:
		return t
	if value.contains(", "):
		var parts := PackedStringArray()
		var any := false
		for part: String in value.split(", "):
			var one := String(base.get_message(StringName(part)))
			if one.is_empty():
				one = _match(part, depth + 1)
			any = any or not one.is_empty()
			parts.append(part if one.is_empty() else one)
		return ", ".join(parts) if any else ""
	return _match(value, depth + 1)


## Builds the template patterns from every translated msgid with placeholders.
func _build() -> void:
	_built = true
	if _spec_rx == null:
		_spec_rx = spec_regex()
	if plurals.is_empty() and base != null:
		plurals = read_plurals(base.resource_path)
	for raw: String in base.get_message_list():
		var msgid := raw
		# Context entries (context, char 4, msgid) are exact lookups only.
		if msgid.is_empty() or msgid.contains(String.chr(4)):
			continue
		var up := msgid.to_upper()
		if up != msgid and not _upper.has(up):
			_upper[up] = msgid
		if plurals.has(msgid):
			var forms := PackedStringArray([msgid, String(plurals[msgid])])
			for src: String in forms:
				if src.contains("%"):
					_add_row(_template(src, "", forms))
			continue
		if not msgid.contains("%") and not msgid.contains("{"):
			continue
		var dst := String(base.get_message(StringName(msgid)))
		if dst.is_empty():
			continue
		_add_row(_template(msgid, dst))
	for list: Variant in _by_head.values():
		(list as Array).sort_custom(_ranks_before)
	for list: Variant in _by_head_upper.values():
		(list as Array).sort_custom(_ranks_before)
	_wild.sort_custom(_ranks_before)


func _add_row(row: Dictionary) -> void:
	if row.is_empty():
		return
	_templates.append(row)
	var head := String(row["head"])
	if head.length() >= 2:
		if not _by_head.has(head):
			_by_head[head] = []
		(_by_head[head] as Array).append(row)
		var up := head.to_upper()
		if not _by_head_upper.has(up):
			_by_head_upper[up] = []
		(_by_head_upper[up] as Array).append(row)
	else:
		_wild.append(row)


## Godot's own `%` specs: %%, flags - + 0, a width, a precision, then
## s c d o x X f v (no space flag, so "5% damage" is plain text).
static func spec_regex() -> RegEx:
	return RegEx.create_from_string(SPEC_PATTERN)


## A template row for [param src] -> [param dst], or {} when it can't be
## matched safely (too few letters, mismatched placeholders). With
## [param plural] ([msgid, msgid_plural], [param src] one of them) the
## translation is picked per count when the row matches ([method _plural_dst]).
func _template(src: String, dst: String, plural: PackedStringArray = PackedStringArray()) -> Dictionary:
	var src_parts := _split(src)
	var dst_parts := _split(dst) if plural.is_empty() else src_parts
	var src_specs: Array[String] = []
	var dst_specs: Array[String] = []
	for p: Variant in src_parts:
		if p is Dictionary:
			src_specs.append(String(p["kind"]))
	for p: Variant in dst_parts:
		if p is Dictionary:
			dst_specs.append(String(p["kind"]))
	if src_specs.is_empty() or src_specs.size() != dst_specs.size():
		return {}
	# Which capture fills each placeholder of the translation: a {name} token
	# the source's token of that name (translators may move tokens), a %
	# spec the source's % spec in the same order.
	var src_names: Array[String] = []
	for p: Variant in src_parts:
		if p is Dictionary:
			src_names.append(String(p.get("name", "")))
	var fill_from: Array[int] = []
	var next_plain := 0
	for p: Variant in dst_parts:
		if not p is Dictionary:
			continue
		var name := String(p.get("name", ""))
		var at := -1
		if not name.is_empty():
			at = src_names.find(name)
		else:
			while next_plain < src_names.size() and not src_names[next_plain].is_empty():
				next_plain += 1
			at = next_plain
			next_plain += 1
		if at < 0 or at >= src_names.size():
			return {}
		fill_from.append(at + 1)
	var letters := 0
	var score := 0
	var pattern := ""
	var anchor := ""
	var pairs: Array[int] = []
	var group := 0
	var paired := false
	for i in src_parts.size():
		var p: Variant = src_parts[i]
		if p is String:
			var lit: String = p
			letters += _letter_rx.search_all(lit).size()
			score += lit.length()
			if lit.length() > anchor.length():
				anchor = lit
			pattern += _escape(lit)
			continue
		group += 1
		if paired:
			paired = false
			continue
		var kind := String(p["kind"])
		var after: Variant = src_parts[i + 1] if i + 1 < src_parts.size() else null
		if kind == "s" and after is Dictionary and String(after["kind"]) == "s":
			# "%s%s": split where the code put a two-space column ("Search
			# %s%s" with "  [drag_body] Drag"), else after the shortest first
			# part ("(%s%s)" with "-" and "$500"). (?| keeps the group numbers.
			pairs.append(group)
			pattern += "(?|(.+?)(\\s{2}.+?)|(.+?)(.+?))"
			paired = true
		else:
			pattern += _capture(kind)
	var numbered := src_specs.any(func(k: String) -> bool: return k != "s" and k != "c")
	if letters < (MIN_NUMBER_TEMPLATE_LETTERS if numbered else MIN_TEMPLATE_LETTERS):
		return {}
	var head := ""
	if src_parts[0] is String:
		head = String(src_parts[0]).substr(0, 2)
	var rx := RegEx.create_from_string("(?s)^" + pattern + "$")
	var rx_upper := RegEx.create_from_string("(?si)^" + pattern + "$")
	if rx == null or not rx.is_valid():
		return {}
	var row := {"rx": rx, "rx_upper": rx_upper, "dst": dst_parts,
		"score": score, "specs": src_specs.size(), "pairs": pairs,
		"head": head, "anchor": anchor, "src": src, "fill_from": fill_from}
	if not plural.is_empty():
		row["plural"] = plural
		row["one"] = src == plural[0]
		row["count_at"] = src_specs.find("d")
	return row


## [param s] as literal Strings and {kind} placeholders ("%%" stays a "%");
## a `{name}` token is {kind: "s", name}.
func _split(s: String) -> Array:
	if _part_rx == null:
		_part_rx = RegEx.create_from_string(SPEC_PATTERN + "|" + TOKEN_PATTERN)
	var out: Array = []
	var at := 0
	var lit := ""
	for m: RegExMatch in _part_rx.search_all(s):
		lit += s.substr(at, m.get_start() - at)
		at = m.get_end()
		if m.get_string(1) == "%":
			lit += "%"
			continue
		if not lit.is_empty():
			out.append(lit)
			lit = ""
		if not m.get_string(3).is_empty():
			out.append({"kind": "s", "name": m.get_string(3)})
		else:
			out.append({"kind": m.get_string(2)})
	lit += s.substr(at)
	if not lit.is_empty():
		out.append(lit)
	return out


static func _capture(kind: String) -> String:
	match kind:
		"d", "o":
			return "(\\s*[-+]?\\d+)"
		"f":
			return "(\\s*[-+]?\\d+(?:\\.\\d+)?)"
		"x", "X":
			return "([0-9a-fA-F]+)"
	return "(.+?)"


static func _escape(s: String) -> String:
	var out := ""
	for c in s:
		if "\\^$.|?*+()[]{}".contains(c):
			out += "\\" + c
		else:
			out += c
	return out
