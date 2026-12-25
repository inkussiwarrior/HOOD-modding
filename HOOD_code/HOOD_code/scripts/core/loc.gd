class_name Loc
extends RefCounted

## Languages: which ones the game ships, the running locale and the fonts that
## draw them. [GameConfig] owns the setting (Settings > GAMEPLAY > Language,
## [member GameConfig.language]) and calls [method apply].
##
## Text follows the locale on its own: Godot translates every Label, Button,
## RichTextLabel text, Label3D, tooltip, tab and popup item ([method
## Object.atr]); [HoodTranslation] also matches text the code formats. Code
## that draws text itself ([method CanvasItem.draw_string]) or types it out
## letter by letter passes it through [method text] first.
##
## Fonts: the pixel font (ari-w9500) draws Latin (Turkish ğ ş ı İ and Polish
## ą ć ę ł ń ó ś ź ż included) and Cyrillic. Chinese, Japanese and Korean
## fall back to a system font chosen per locale ([constant CJK_FONTS]): Han
## characters are drawn
## differently in Simplified Chinese, Traditional Chinese and Japanese, and
## Korean needs a Hangul face, so the fallback follows the language.
## The fallback is set on the loaded pixel-font resources themselves, so every
## theme, scene, Label3D and draw call that uses them picks it up.
##
## Files: `localization/<locale>.po` (registered in project.godot), template
## `localization/hood.pot` from `tools/extract_strings.py`, checker
## `tools/check_po.py`. See CORE.md "Localization".

## Shipped locales, in the Settings list order.
const LOCALES: Array[String] = ["en", "ru", "es", "zh_CN", "zh_TW", "pt_BR", "ja", "ko", "de", "fr", "it", "tr", "pl"]
## Each language named in itself (the Settings list never translates these).
const NATIVE_NAMES := {  # NO_TRANSLATE
	"en": "English",
	"ru": "Русский",
	"es": "Español (España)",
	"zh_CN": "简体中文",
	"zh_TW": "繁體中文",
	"pt_BR": "Português (Brasil)",
	"ja": "日本語",
	"ko": "한국어",
	"de": "Deutsch",
	"fr": "Français",
	"it": "Italiano",
	"tr": "Türkçe",
	"pl": "Polski",
}
## System fonts for Chinese / Japanese / Korean, first found wins (Windows,
## then Linux / Steam Deck, then macOS names).
const CJK_FONTS := {  # NO_TRANSLATE
	"zh_CN": ["Microsoft YaHei", "Microsoft YaHei UI", "SimSun", "Noto Sans CJK SC",
		"Noto Sans SC", "Source Han Sans SC", "WenQuanYi Micro Hei", "PingFang SC"],
	"zh_TW": ["Microsoft JhengHei", "Microsoft JhengHei UI", "MingLiU", "PMingLiU",
		"Noto Sans CJK TC", "Noto Sans TC", "Source Han Sans TC", "PingFang TC"],
	"ja": ["Yu Gothic", "Yu Gothic UI", "Meiryo", "MS Gothic", "Noto Sans CJK JP",
		"Noto Sans JP", "Source Han Sans JP", "Hiragino Sans", "Hiragino Kaku Gothic ProN"],
	"ko": ["Malgun Gothic", "맑은 고딕", "Gulim", "굴림", "Dotum", "돋움", "Batang", "바탕",
		"Noto Sans CJK KR", "Noto Sans KR", "Source Han Sans KR", "NanumGothic", "나눔고딕",
		"Apple SD Gothic Neo", "AppleGothic"],
}
## Every face of the pixel font; the bold ones get a bold fallback.
const FONT_PATHS := {
	"res://fonts/ari-w9500.ttf": 400,
	"res://fonts/ari-w9500-bold.ttf": 700,
	"res://fonts/ari-w9500-condensed.ttf": 400,
	"res://fonts/ari-w9500-condensed-bold.ttf": 700,
	"res://fonts/ari-w9500-condensed-display.ttf": 700,
}
const POT_PATH := "res://localization/hood.pot"
## `--pseudo-locale` (dev / capture only): every msgid of hood.pot shows as
## «Ŝtríñg», so English text that still shows was never translated.
const PSEUDO_LOCALE := "eo"
const SETTING_TRANSLATIONS := "internationalization/locale/translations"

static var _installed := false
## The [HoodTranslation]s this run added to the TranslationServer.
static var _wrappers: Array[Translation] = []
## Mods' translations ([method add_mod_translation]).
static var _mod_translations: Array[Translation] = []
static var _locale := "en"
## Loaded pixel-font faces, kept so the cached resources (and their
## fallbacks) live for the whole run.
static var _fonts: Array[Font] = []
## weight -> SystemFont for the current CJK locale.
static var _fallbacks: Dictionary = {}
static var _fallback_locale := ""


## Swaps every project translation for a [HoodTranslation] around it. Once,
## before the first [method apply].
static func install() -> void:
	if _installed:
		return
	_installed = true
	var paths: PackedStringArray = ProjectSettings.get_setting(SETTING_TRANSLATIONS, PackedStringArray())
	for path: String in paths:
		var po := load(path) as Translation
		if po == null or po is HoodTranslation:
			continue
		TranslationServer.remove_translation(po)
		var wrapper := HoodTranslation.wrap(po)
		_wrappers.append(wrapper)
		TranslationServer.add_translation(wrapper)
	for path: String in FONT_PATHS:
		var f := load(path) as Font
		if f != null:
			_fonts.append(f)


## Registers a mod's translation ([HoodApi] `lang/<locale>.json`) ahead of
## the game's: the game's [HoodTranslation] also matches lines it only
## partly knows, so it goes back to the end and a mod's exact text wins.
static func add_mod_translation(t: Translation) -> void:
	if t == null:
		return
	TranslationServer.add_translation(t)
	_mod_translations.append(t)
	for wrapper: Translation in _wrappers:
		TranslationServer.remove_translation(wrapper)
		TranslationServer.add_translation(wrapper)


## Takes a mod's translation from [method add_mod_translation] back out.
static func remove_mod_translation(t: Translation) -> void:
	if t == null or not _mod_translations.has(t):
		return
	TranslationServer.remove_translation(t)
	_mod_translations.erase(t)


## Takes the script translations back out of the TranslationServer before
## the engine shuts down (it outlives GDScript, and freeing a script object
## that late crashes on quit). [GameConfig] calls it on exit.
static func uninstall() -> void:
	for wrapper: Translation in _wrappers:
		TranslationServer.remove_translation(wrapper)
	_wrappers.clear()
	for t: Translation in _mod_translations:
		TranslationServer.remove_translation(t)
	_mod_translations.clear()
	for f: Font in _fonts:
		f.fallbacks = []
	_fallbacks.clear()
	_fallback_locale = ""


## The locale [param wanted] runs as: a shipped one, else the OS language
## when shipped, else English. "" means "follow the OS".
static func resolve(wanted: String) -> String:
	if wanted == PSEUDO_LOCALE:
		return wanted
	if wanted in LOCALES:
		return wanted
	return os_locale() if wanted.is_empty() else "en"


## The OS language when the game ships it (zh_HK / zh_MO read as zh_TW,
## pt_PT as pt_BR, any es_* as es, ko_KR as ko, pl_PL as pl), else English.
static func os_locale() -> String:
	return locale_for(OS.get_locale(), OS.get_locale_language())


## The shipped locale for an OS locale string ([param full] "ko_KR", "zh_HK",
## "pt_PT"; [param lang] its language part, read from [param full] when empty).
static func locale_for(full: String, lang: String = "") -> String:
	if lang.is_empty():
		lang = full.get_slice("_", 0).get_slice("-", 0)
	if lang == "zh":
		var trad := full.contains("TW") or full.contains("HK") or full.contains("MO") or full.contains("Hant")
		return "zh_TW" if trad else "zh_CN"
	if lang == "pt":
		return "pt_BR"
	for code: String in LOCALES:
		if code == lang:
			return code
	return "en"


## Switches the running language and its fonts. Labels re-translate on their
## own; [GameConfig] tells the code-built text to rebuild.
static func apply(locale: String) -> void:
	install()
	_locale = resolve(locale)
	TranslationServer.set_locale(_locale)
	_apply_fonts(_locale)


static func current() -> String:
	return _locale


static func is_english() -> bool:
	return _locale == "en"


## [param s] in the current language: exact, or a formatted line matched to
## its template ([HoodTranslation]). For text Godot does not translate by
## itself: draw calls, typed-out text, static code. Never on text that is
## sent to other players or saved (they translate on their own screen).
## [param context] picks a msgctxt entry (the same English word translated
## two ways, e.g. a compass "N").
static func text(s: String, context: StringName = &"") -> String:
	if _locale == "en" or s.is_empty():
		return s
	return String(TranslationServer.translate(s, context))


## The English [param singular] or [param plural] line for [param n] (1 is
## singular), still with its placeholders: [code]Loc.plural("%d rack
## powered.", "%d racks powered.", n) % n[/code]. For every counted line,
## including text that is sent or saved: the screen that shows it picks the
## language's own plural form from the line's first %d ([HoodTranslation]).
## The extractor writes both forms as one msgid / msgid_plural entry.
static func plural(singular: String, plural_form: String, n: int) -> String:
	return singular if n == 1 else plural_form


## A prompt's verb and the thing it acts on ("Open" + "Garage Door"), in
## the language's own order: the .po translates "{verb} {object}" (German may
## write "{object}: {verb}"). English stays "Open Garage Door".
## [param object_context]: the msgctxt of the object's name
## ([member Interactable.name_context]).
static func verb_object(verb: String, object: String, object_context: StringName = &"") -> String:
	if _locale == "en":
		return "%s %s" % [verb, object]
	# TRANSLATORS: interaction prompt, a verb (Open, Use, Talk to) and the thing's name. Reorder or add a colon as your grammar needs.
	return text("{verb} {object}").format({"verb": text(verb), "object": text(object, object_context)})


## [param s] in capitals as [param locale] (default: the running language)
## writes them. [method String.to_upper] ignores the language: Turkish and
## Azerbaijani write the capital of "i" as "İ" (and of "ı" as "I"). Use it
## wherever code upper-cases text a player reads in their own language.
## [param english]: the English the text came from; a word of it that the
## translation kept (a name such as "First Midtown Bank") stays in English
## capitals ("FIRST", not "FİRST").
static func upper(s: String, locale: String = "", english: String = "") -> String:
	var lang := (_locale if locale.is_empty() else locale).get_slice("_", 0)
	if lang != "tr" and lang != "az":
		return s.to_upper()
	if english.is_empty():
		return s.replace("i", "İ").to_upper()
	var kept := {}
	for word: String in _letter_runs(english):
		kept[word.to_upper()] = true
	var out := ""
	var at := 0
	for word: String in _letter_runs(s):
		var start := s.find(word, at)
		out += s.substr(at, start - at)
		out += word.to_upper() if kept.has(word.to_upper()) else word.replace("i", "İ").to_upper()
		at = start + word.length()
	return out + s.substr(at)


## The runs of letters in [param s], in order ("Pizza Row'da" -> Pizza, Row, da).
static func _letter_runs(s: String) -> PackedStringArray:
	var runs := PackedStringArray()
	var word := ""
	for c: String in s:
		if c.to_upper() != c.to_lower():
			word += c
		elif not word.is_empty():
			runs.append(word)
			word = ""
	if not word.is_empty():
		runs.append(word)
	return runs


static func native_name(locale: String) -> String:
	return String(NATIVE_NAMES.get(locale, locale))


# --------------------------------------------------------------------------
# Fonts
# --------------------------------------------------------------------------

## Points the pixel font's fallback at the CJK system font for [param locale]
## (none for Latin and Cyrillic: the pixel font draws those, and Godot's own
## system fallback still covers a stray character such as a player name or
## the Settings language list).
static func _apply_fonts(locale: String) -> void:
	var family := locale if CJK_FONTS.has(locale) else ""
	if family == _fallback_locale and not _fonts.is_empty():
		return
	_fallback_locale = family
	_fallbacks.clear()
	for f: Font in _fonts:
		var weight := int(FONT_PATHS.get(f.resource_path, 400))
		var chain: Array[Font] = []
		if not family.is_empty():
			chain.append(cjk_font(family, weight))
		f.fallbacks = chain
	var base := ThemeDB.fallback_font
	if base != null and not (base in _fonts):
		var chain: Array[Font] = []
		if not family.is_empty():
			chain.append(cjk_font(family, 400))
		base.fallbacks = chain


## The system font drawing [param locale]'s Han / kana / Hangul at [param weight].
## Grey antialiasing and light hinting keep small CJK text crisp next to the
## pixel font.
static func cjk_font(locale: String, weight: int = 400) -> SystemFont:
	var key := "%s:%d" % [locale, weight]
	if _fallbacks.has(key):
		return _fallbacks[key]
	var sf := SystemFont.new()
	sf.font_names = PackedStringArray(CJK_FONTS.get(locale, CJK_FONTS["zh_CN"]))
	sf.font_weight = weight
	sf.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	sf.hinting = TextServer.HINTING_LIGHT
	sf.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
	sf.allow_system_fallback = true
	_fallbacks[key] = sf
	return sf


# --------------------------------------------------------------------------
# Pseudo locale (verification)
# --------------------------------------------------------------------------

## A word in each language's script that [method use_pseudo] puts in front of
## every line, to look at that language's fonts at every size.
const PSEUDO_SAMPLES := {  # NO_TRANSLATE
	"ru": "Жёлтый ", "zh_CN": "汉字简体 ", "zh_TW": "漢字繁體 ", "ja": "かな漢字 ",
	"ko": "한글 ", "de": "Größe ", "es": "Año ", "pt_BR": "Ação ",
	"fr": "Château ", "it": "Città ", "tr": "Işık İğne ",
	"pl": "Źdźbło Łąkę ",
}


## Loads hood.pot as a pseudo translation under [constant PSEUDO_LOCALE] and
## switches to it. Every extracted msgid then reads «Ŝtríñg»: text that still
## shows plain English never went through translation. With [param script]
## (a shipped locale) each line also starts with a word in that language's
## script, drawn with that locale's fonts.
static func use_pseudo(script: String = "") -> void:
	install()
	var pseudo := Translation.new()
	pseudo.locale = PSEUDO_LOCALE
	var sample := String(PSEUDO_SAMPLES.get(script, ""))
	var plurals := {}
	for row: Array in read_po(POT_PATH):
		var msgid: String = row[1]
		if msgid.is_empty():
			continue
		var forms := PackedStringArray()
		for english: String in [msgid, String(row[3])]:
			if english.is_empty():
				continue
			var shown := pseudo_text(english)
			if not sample.is_empty():
				shown = "«" + sample + shown.substr(1)
			forms.append(shown)
		if forms.size() > 1:
			plurals[msgid] = String(row[3])
			pseudo.add_plural_message(StringName(msgid), forms, StringName(row[0]))
		else:
			pseudo.add_message(StringName(msgid), StringName(forms[0]), StringName(row[0]))
	var wrapper := HoodTranslation.wrap(pseudo)
	wrapper.plurals = plurals
	_wrappers.append(wrapper)
	TranslationServer.add_translation(wrapper)
	_locale = PSEUDO_LOCALE
	TranslationServer.set_locale(PSEUDO_LOCALE)
	_apply_fonts(script if script in LOCALES else "en")


## «msgid» with its vowels accented; placeholders, [KEYS], {tokens} and
## BBCode stay as they are.
static func pseudo_text(msgid: String) -> String:
	const PLAIN := "aeiouAEIOUcnsy"
	const FANCY := "áéíöüÅÉÎÖÜçñšý"  # NO_TRANSLATE
	var out := ""
	var i := 0
	var n := msgid.length()
	var specs := {}
	for m: RegExMatch in HoodTranslation.spec_regex().search_all(msgid):
		specs[m.get_start()] = m.get_end()
	while i < n:
		var c := msgid[i]
		if specs.has(i):
			out += msgid.substr(i, int(specs[i]) - i)
			i = int(specs[i])
			continue
		if c == "[" or c == "{":
			var close := "]" if c == "[" else "}"
			var k := msgid.find(close, i)
			if k > i:
				out += msgid.substr(i, k - i + 1)
				i = k + 1
				continue
		var at := PLAIN.find(c)
		out += FANCY[at] if at >= 0 else c
		i += 1
	return "«" + out + "»"


## [msgctxt, msgid, msgstr, msgid_plural] rows of a .po / .pot file
## (plural entries keep msgstr[0]; msgid_plural is "" for the others).
## Enough of the format for the files tools/extract_strings.py writes.
static func read_po(path: String) -> Array:
	var rows: Array = []
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return rows
	var cur := {}
	var field := ""
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		if line.begins_with("msgctxt "):
			if cur.has("str"):
				rows.append(_row(cur))
				cur = {}
			cur["ctx"] = _po_unquote(line.substr(8))
			field = "ctx"
		elif line.begins_with("msgid_plural "):
			cur["plural"] = _po_unquote(line.substr(13))
			field = "plural"
		elif line.begins_with("msgid "):
			if cur.has("str"):
				rows.append(_row(cur))
				cur = {}
			cur["id"] = _po_unquote(line.substr(6))
			field = "id"
		elif line.begins_with("msgstr[0] "):
			cur["str"] = _po_unquote(line.substr(10))
			field = "str"
		elif line.begins_with("msgstr["):
			field = ""
		elif line.begins_with("msgstr "):
			cur["str"] = _po_unquote(line.substr(7))
			field = "str"
		elif line.begins_with("\"") and not field.is_empty():
			cur[field] = String(cur.get(field, "")) + _po_unquote(line)
	if cur.has("str"):
		rows.append(_row(cur))
	return rows


static func _row(cur: Dictionary) -> Array:
	return [cur.get("ctx", ""), cur.get("id", ""), cur["str"], cur.get("plural", "")]


static func _po_unquote(q: String) -> String:
	q = q.strip_edges()
	if q.length() >= 2 and q.begins_with("\"") and q.ends_with("\""):
		q = q.substr(1, q.length() - 2)
	return q.c_unescape()
