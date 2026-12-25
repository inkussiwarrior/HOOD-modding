extends RefCounted

## `hood.ui`: change the game's own UI (main menu, HUD, phone, any window) so
## a mod looks built in.
##
##   hood.ui.on_node("MainMenu", func(menu): ...)                  # class_name, script path or "name:Node"
##   hood.ui.on_node("res://scripts/ui/hud.gd", func(hud): ...)
##   hood.ui.on_window(&"menu_settings", func(w): ...)              # any JuicyWindow by window_id
##   hood.ui.add_menu_button("MY MOD", func(): hood.ui.open(&"mymod_window"), mod.id)
##   hood.ui.window(&"mymod_window", "My Mod", func(box: VBoxContainer, w):
##       box.add_child(hood.ui.text("Hello")), {"width": 420})
##   hood.ui.add_hud(func() -> Control: return my_widget)          # built into every HUD
##   hood.ui.toast("Saved!", 1)                                    # 0 info, 1 good, 2 warn, 3 error
##
## Mods can also have a SETTINGS button in the MODS window: a
## _mod_settings(box: VBoxContainer, hood) function in the entry script.

const HUD_SCRIPT := "res://scripts/ui/hud.gd"
const ModWindow := preload("res://scripts/modding/api/mod_window.gd")

var hood
## [{match: String, cb: Callable}]
var _node_hooks: Array[Dictionary] = []
## id -> {title, build, opts}
var _windows: Dictionary = {}
## [{make: Callable, mod}]
var _hud_parts: Array[Dictionary] = []
var _tree: SceneTree
var _hud_hooked := false


func _init(api: Variant) -> void:
	hood = api


## Called once the game is up: hooks registered so far look at what exists now.
func attach(tree: SceneTree) -> void:
	_tree = tree
	if not _node_hooks.is_empty():
		_listen()
		for hook: Dictionary in _node_hooks:
			_scan(tree.root, hook)


# --------------------------------------------------------------------------
# Hooks on game nodes
# --------------------------------------------------------------------------

## [param callback](node) for every node, now and later, whose script (or a
## base of it) has the class_name or res:// path [param match], or whose name
## is [code]match[/code] after "name:". Once per node, when it is ready.
func on_node(match: String, callback: Callable) -> void:
	_node_hooks.append({"match": match, "cb": callback})
	if _tree != null:
		_listen()
		_scan(_tree.root, _node_hooks[-1])


## [param callback](window) for the game window [param window_id] (any [JuicyWindow]).
func on_window(window_id: StringName, callback: Callable) -> void:
	on_node("JuicyWindow", func(w: Node) -> void:
		if StringName(w.get(&"window_id")) == window_id:
			callback.call(w))


## A row on the title screen's monitor, styled like the game's own: above
## QUIT, or under the row [param after] names (e.g. "PlayRow").
func add_menu_button(label: String, callback: Callable, mod_id: String = "", accent: bool = false,
		after: String = "") -> void:
	MainMenu.add_mod_row({"label": label, "action": callback, "accent": accent, "after": after, "mod": mod_id})
	hood.log_info("menu button '%s'" % label, mod_id)


## [param make]() -> Control, added to every HUD as it is built (and to the
## one up now).
func add_hud(make: Callable, mod_id: String = "") -> void:
	_hud_parts.append({"make": make, "mod": mod_id})
	if not _hud_hooked:
		_hud_hooked = true
		on_node(HUD_SCRIPT, _decorate_hud)
	else:
		var hud := UIManager.hud_node() if UIManager != null else null
		if hud != null:
			_add_hud_part(hud, _hud_parts[-1])


## A line in the toast column: [param kind] 0 info, 1 good, 2 warn, 3 error.
func toast(text: String, kind: int = 0, seconds: float = 3.0) -> void:
	UIManager.call(&"toast", hood.t(text), clampi(kind, 0, 3), seconds)


# --------------------------------------------------------------------------
# Windows
# --------------------------------------------------------------------------

## Registers a window: a real [JuicyWindow] (the game's theme, open / close
## animation, sounds, Esc to close). [param build](box: VBoxContainer, window)
## fills it. [param opts]: width, legacy (menu look; default: in menus),
## pauses_game, blocks_gameplay, on_open(window), on_close(window).
func window(id: StringName, title: String, build: Callable, opts: Dictionary = {}) -> void:
	_windows[id] = {"title": title, "build": build, "opts": opts}


func open(id: StringName) -> void:
	if _ensure(id) != null:
		UIManager.open(id)


func close(id: StringName) -> void:
	UIManager.close(id)


func toggle(id: StringName) -> void:
	var w := UIManager.find_window(id)
	if w != null and w.is_open:
		w.close()
	else:
		open(id)


## Closes and forgets the window [param id] (tools and tests).
func remove_window(id: StringName) -> void:
	_windows.erase(id)
	var w := UIManager.find_window(id)
	if w is ModWindow:
		UIManager.close(id)
		w.queue_free()


## Takes [param mod_id]'s menu rows and HUD parts away (tools and tests).
func forget_mod(mod_id: String) -> void:
	MainMenu.remove_mod_rows(mod_id)
	for i in range(_hud_parts.size() - 1, -1, -1):
		if String(_hud_parts[i]["mod"]) == mod_id:
			_hud_parts.remove_at(i)
	var hud := UIManager.hud_node() if UIManager != null else null
	if hud != null:
		for node: Node in hud.get_children():
			if String(node.get_meta(&"hood_mod", "")) == mod_id:
				node.queue_free()


func _ensure(id: StringName) -> JuicyWindow:
	var w := UIManager.find_window(id)
	if w != null:
		return w
	if not _windows.has(id):
		hood.log_error("ui.open: no window '%s' (register it with hood.ui.window)" % id)
		return null
	var def: Dictionary = _windows[id]
	var opts: Dictionary = (def["opts"] as Dictionary).duplicate()
	if not opts.has("legacy"):
		opts["legacy"] = UIManager.local_player == null
	var win: JuicyWindow = ModWindow.new()
	win.call(&"setup", id, hood.t(String(def["title"])), def["build"], opts, hood)
	_ui_parent().add_child(win)
	return win


## Where mod windows go: beside the game's own (the title menu's parent, the
## game's UI root), else a CanvasLayer of their own.
func _ui_parent() -> Node:
	var menu := UIManager.find_window(&"main_menu")
	if menu != null and menu.get_parent() != null:
		return menu.get_parent()
	var root: Node = _tree.root
	var layer := root.get_node_or_null(^"HoodUILayer")
	if layer == null:
		layer = CanvasLayer.new()
		layer.name = "HoodUILayer"
		(layer as CanvasLayer).layer = 90
		root.add_child(layer)
	return layer


# --------------------------------------------------------------------------
# A style kit in the game's fonts and colours
# --------------------------------------------------------------------------

func title(s: String) -> Label:
	var l := text_label(s, UIThemeLegacy.FONT_LG, UIThemeLegacy.ACCENT)
	l.add_theme_font_override("font", UIThemeLegacy.font_title())
	return l


func text(s: String, dim: bool = false) -> Label:
	return text_label(s, UIThemeLegacy.FONT_MD, UIThemeLegacy.TEXT_DIM if dim else UIThemeLegacy.TEXT)


func text_label(s: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = hood.t(s)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func button(s: String, on_press: Callable, size: int = UIThemeLegacy.FONT_LG) -> Button:
	var b := Button.new()
	b.text = hood.t(s)
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	UIThemeLegacy.apply_text_button(b, size)
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.pressed.connect(func() -> void:
		Sfx.play_ui(&"ui_menu_click", -12.0)
		on_press.call())
	return b


func rule() -> ColorRect:
	var r := ColorRect.new()
	r.color = Color(1, 1, 1, 0.16)
	r.custom_minimum_size = Vector2(0, 1)
	return r


# --------------------------------------------------------------------------
# Internals
# --------------------------------------------------------------------------

## The tree tells us about new nodes only while a mod hooks some.
func _listen() -> void:
	if _tree != null and not _tree.node_added.is_connected(_on_node_added):
		_tree.node_added.connect(_on_node_added)


func _on_node_added(node: Node) -> void:
	if node.get_script() == null and not _has_name_hooks():
		return
	for hook: Dictionary in _node_hooks:
		if matches(node, String(hook["match"])):
			_when_ready(node, hook["cb"])


func _has_name_hooks() -> bool:
	for hook: Dictionary in _node_hooks:
		if String(hook["match"]).begins_with("name:"):
			return true
	return false


func _scan(node: Node, hook: Dictionary) -> void:
	if matches(node, String(hook["match"])):
		_when_ready(node, hook["cb"])
	for child: Node in node.get_children():
		_scan(child, hook)


## [param node]'s script, or one it extends, has the class_name or path
## [param match]; or "name:X" and the node is named X.
static func matches(node: Node, match: String) -> bool:
	if match.begins_with("name:"):
		return String(node.name) == match.substr(5)
	var script := node.get_script() as Script
	while script != null:
		if script.resource_path == match or String(script.get_global_name()) == match:
			return true
		script = script.get_base_script()
	return false


func _when_ready(node: Node, callback: Callable) -> void:
	if node.is_node_ready():
		callback.call_deferred(node)
	else:
		node.ready.connect(func() -> void: callback.call(node), CONNECT_ONE_SHOT)


func _decorate_hud(hud: Node) -> void:
	for part: Dictionary in _hud_parts:
		_add_hud_part(hud, part)


func _add_hud_part(hud: Node, part: Dictionary) -> void:
	var made: Variant = (part["make"] as Callable).call()
	if made is Node:
		(made as Node).set_meta(&"hood_mod", part["mod"])
		hud.add_child(made)
	else:
		hood.log_error("ui.add_hud: the maker returned no node", part["mod"])
