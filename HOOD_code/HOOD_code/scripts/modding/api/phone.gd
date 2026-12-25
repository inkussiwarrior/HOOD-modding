extends RefCounted

## `hood.phone`: the in-game phone ([PhoneWindow]). Add apps, change what an
## app does, edit any page after it is built.
##
##   hood.phone.add_app({
##       "id": "mymod_radio", "label": "Radio", "glyph": &"music",   # or "icon": Texture2D
##       "build": func(page: VBoxContainer, ui) -> void:
##           page.add_child(ui.title("RADIO"))
##           page.add_child(ui.button("Play", func(): print("play"))),
##       "on_open": func(page, phone): pass,      # optional
##       "on_close": func(page, phone): pass,     # optional
##       "on_back": func(page, phone) -> bool: return false,   # true = you handled Back
##   }, mod.id)
##   hood.phone.override_app(&"taxi", func(phone): print("my taxi"))
##   hood.phone.on_built(func(phone, screen_root): pass)
##   hood.phone.remove_app(&"map")
##   hood.phone.open("mymod_radio")
##
## The game's apps: jobs, bank, quests, map, messages, taxi. Glyphs are the
## game's drawn icons ([method HubTile.paint_glyph]): gun bag cash card news
## person backpack crew house garage jobs bank quests map messages music
## truck leaf wrench taxi car key lock star phone shop gear ...

var hood
## App id -> its definition as the mod gave it.
var apps: Dictionary = {}


func _init(api: Variant) -> void:
	hood = api


## The live app list ([member PhoneWindow.APPS]): [{id, label, icon, glyph?, texture?}].
func app_list() -> Array[Dictionary]:
	return PhoneWindow.APPS


func add_app(def: Dictionary, mod_id: String = "") -> bool:
	var id := String(def.get("id", ""))
	if id == "":
		hood.log_error("phone.add_app: needs an id", mod_id)
		return false
	var own := def.duplicate()
	own["_mod"] = mod_id
	apps[id] = own
	var build: Callable = own.get("build", Callable())
	var ok := PhoneWindow.add_mod_app({
		"id": id, "label": hood.t(String(own.get("label", id))), "glyph": StringName(own.get("glyph", &"phone")),
		"texture": own.get("icon") if own.get("icon") is Texture2D else null,
		"build": func(page: VBoxContainer, phone_window: PhoneWindow) -> void:
			if build.is_valid():
				build.call(page, PhoneUI.new(phone_window, hood))
			else:
				page.add_child(PhoneUI.new(phone_window, hood).title(String(own.get("label", id)).to_upper())),
		"on_open": own.get("on_open", Callable()),
		"on_close": own.get("on_close", Callable()),
		"on_back": own.get("on_back", Callable()),
	})
	if ok:
		hood.log_info("phone app '%s'" % own.get("label", id), mod_id)
	else:
		hood.log_error("phone.add_app: '%s' is not a usable id" % id, mod_id)
	return ok


func remove_app(id: StringName) -> void:
	apps.erase(String(id))
	PhoneWindow.remove_app(id)


## Takes [param mod_id]'s apps off the phone (tools and tests).
func forget_mod(mod_id: String) -> void:
	for id: String in apps.keys():
		if String((apps[id] as Dictionary).get("_mod", "")) == mod_id:
			remove_app(StringName(id))


## Pressing app [param id] (the game's or a mod's) calls [param callback](phone)
## instead of opening its page.
func override_app(id: StringName, callback: Callable) -> void:
	PhoneWindow.app_overrides[String(id)] = callback


## [param callback](phone, screen_root) runs each time a phone screen is built
## (the game's pages are its children: Home, Menu, Bank, Jobs, Taxi, ...).
func on_built(callback: Callable) -> void:
	PhoneWindow.built_hooks.append(callback)


## Opens the phone on an app page (a mod's or the game's).
func open(id: String) -> void:
	UIManager._open_phone_page(StringName(id))


## The page of a mod app on the phone (null before the phone is built).
func page(app_id: String) -> Control:
	var phone := UIManager.find_window(&"phone") as PhoneWindow
	return phone.mod_page(app_id) if phone != null else null


## A small kit in the phone's own look, handed to an app's build().
class PhoneUI:
	var phone: PhoneWindow
	var hood

	func _init(p: PhoneWindow, api: Variant) -> void:
		phone = p
		hood = api

	func title(text: String) -> Control:
		var l := phone._mono_label(hood.t(text), PhoneWindow.FONT_STATUS, PhoneWindow.DIM)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		return phone._padded(l, 8, 10, 8, 2)

	func label(text: String, size: int = 18, dim: bool = false) -> Label:
		var l := phone._mono_label(hood.t(text), size, PhoneWindow.DIM if dim else PhoneWindow.FG)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		return l

	func big(text: String) -> Label:
		var l := label(text, 28)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		return l

	func button(text: String, on_press: Callable) -> Button:
		var b := phone._make_text_button(hood.t(text))
		b.pressed.connect(on_press)
		return b

	func padded(child: Control, left: int = 8, top: int = 4, right: int = 8, bottom: int = 4) -> MarginContainer:
		return phone._padded(child, left, top, right, bottom)

	## A scrolling column in [param parent]; add rows to the VBoxContainer it returns.
	func list(parent: Control) -> VBoxContainer:
		var scroll := ScrollContainer.new()
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		phone._style_scroll(scroll)
		parent.add_child(scroll)
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", 6)
		scroll.add_child(phone._padded(col, 10, 4, 10, 4))
		return col

	func back_hint() -> Control:
		var hint := phone._padded(phone._back_hint(true), 8, 8, 8, 10)
		hint.size_flags_vertical = Control.SIZE_EXPAND_FILL
		return hint
