class_name GameCursor
extends Object

## The game's mouse cursor: [constant PATH] (the owner's pointer, 32x32, tip on
## the top-left pixel = hotspot 0,0), set once at boot by [UIManager] for every
## shape, so menus, windows and pause all show it. Falls back to the older
## arrow.png, then to the painted pixel arrow below.
##
## [b]Software cursor[/b]: in fullscreen (exclusive or borderless) the game
## draws the pointer itself on [constant LAYER] ([Overlay], built by
## [method install]) and the OS cursor image is a blank one. An OS custom
## cursor over a fullscreen window that Windows flips straight to the display
## can go missing (some GPU / driver combos, hybrid laptops, pointer trails,
## Magnifier, cursor overlay tools); a pointer drawn into the frame always
## shows. Windowed keeps the OS cursor. `--soft-cursor` / `--os-cursor` (or
## [member mode_override]) force one.

const PATH := "res://assets/UI/Cursors/pointer.png"
const FALLBACK_PATH := "res://assets/UI/Cursors/arrow.png"
## Arrow tip in [constant PATH].
const HOTSPOT := Vector2(0, 0)
const FILL := Color("f6e6de")
const SCALE := 2
## Canvas layer of the software cursor: over every window, toast and the
## embedded popups (Godot draws those on layer 1024).
const LAYER := 4096
## The pointer is drawn this many window pixels per image pixel per this many
## window pixels of height (1 up to 1440p, 2 at 4K), like a 32 px OS cursor.
const PX_PER_HEIGHT := 1440.0
## Side of the blank OS cursor image used while the software one draws.
const BLANK_SIZE := 16
enum Mode { AUTO = -1, OS = 0, SOFTWARE = 1 }
const ROWS: PackedStringArray = [
	"X           ",
	"XX          ",
	"X.X         ",
	"X..X        ",
	"X...X       ",
	"X....X      ",
	"X.....X     ",
	"X......X    ",
	"X.......X   ",
	"X........X  ",
	"X.........X ",
	"X..........X",
	"X......XXXXX",
	"X.....XX    ",
	"X....X.X    ",
	"X...X  X    ",
	"X..X        ",
	"X.X         ",
	"XX          ",
	"X           ",
]

## [enum Mode]: AUTO = software in fullscreen only. Tests and the command line
## ([method install]) set it.
static var mode_override: int = Mode.AUTO
## True while the software cursor is in charge (the OS image is blank).
static var software: bool = false
static var _texture: Texture2D
static var _blank: Texture2D
static var _applied: bool = false
static var _overlay: Overlay


## Shapes the pointer image is set for (the rest keep the OS default:
## I-beam, resize arrows).
const SHAPES: Array[Input.CursorShape] = [
	Input.CURSOR_ARROW,
	Input.CURSOR_POINTING_HAND,
	Input.CURSOR_CROSS,
	Input.CURSOR_MOVE,
	Input.CURSOR_DRAG,
	Input.CURSOR_CAN_DROP,
	Input.CURSOR_FORBIDDEN,
	Input.CURSOR_BUSY,
	Input.CURSOR_WAIT,
]
## Every shape (all blank while the software cursor draws).
const SHAPE_COUNT := 17


static func apply() -> void:
	if _applied:
		return
	if _headless():
		return
	if software:
		var blank := blank_texture()
		for shape: int in SHAPE_COUNT:
			Input.set_custom_mouse_cursor(blank, shape as Input.CursorShape, Vector2.ZERO)
		_applied = true
		return
	var tex := texture()
	if tex == null:
		return
	for shape: Input.CursorShape in SHAPES:
		Input.set_custom_mouse_cursor(tex, shape, HOTSPOT)
	_applied = true


## Sets the cursor image again from scratch (the OS cursor is rebuilt, not
## taken from the engine's cache): after an alt-tab, a fullscreen switch or
## a monitor change ([method UIManager.reassert_cursor]), or a switch between
## the OS and the software cursor.
static func reapply() -> void:
	if _headless():
		return
	if _applied:
		for shape: int in SHAPE_COUNT:
			Input.set_custom_mouse_cursor(null, shape as Input.CursorShape)
	_applied = false
	apply()


## Builds the software cursor layer under [param host] (UIManager) and reads
## `--soft-cursor` / `--os-cursor`.
static func install(host: Node) -> void:
	var args := OS.get_cmdline_user_args()
	if args.has("--soft-cursor"):
		mode_override = Mode.SOFTWARE
	elif args.has("--os-cursor"):
		mode_override = Mode.OS
	if _overlay == null or not is_instance_valid(_overlay):
		_overlay = Overlay.new()
		_overlay.name = "SoftCursor"
		host.add_child(_overlay)
	sync()
	apply()


## The software cursor should be in charge: forced, or the window is
## fullscreen (either kind; headless has no window mode, so it reads the
## fullscreen setting).
static func software_wanted() -> bool:
	if mode_override != Mode.AUTO:
		return mode_override == Mode.SOFTWARE
	if _headless():
		# By path, not the autoload name: `--script` tools compile this first.
		var config := _autoload(^"GameConfig")
		return config != null and bool(config.get(&"fullscreen"))
	var mode := DisplayServer.window_get_mode()
	return mode == DisplayServer.WINDOW_MODE_FULLSCREEN \
		or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN


## Switches between the OS and the software cursor when the window mode (or
## the override) asks for the other one.
static func sync() -> void:
	var want := software_wanted()
	if want == software:
		return
	software = want
	reapply()


## The mouse is free and its pointer should show: visible or confined (in
## headless, the mode the game wants), the window is up and the mouse is over
## it.
static func pointer_shown() -> bool:
	if _headless():
		# Headless always reports a visible mouse: read the game's state.
		var ui := _autoload(^"UIManager")
		if ui == null:
			return true
		var wanted := int(ui.get(&"mouse_mode_wanted"))
		return not bool(ui.get(&"cinematic")) \
			and (wanted == Input.MOUSE_MODE_VISIBLE or wanted == Input.MOUSE_MODE_CONFINED)
	var mode := Input.mouse_mode
	if mode != Input.MOUSE_MODE_VISIBLE and mode != Input.MOUSE_MODE_CONFINED:
		return false
	if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MINIMIZED:
		return false
	var box := Rect2i(DisplayServer.window_get_position(), DisplayServer.window_get_size())
	return box.has_point(DisplayServer.mouse_get_position())


static func _autoload(path: NodePath) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(path) if tree != null and tree.root != null else null


## The software cursor should be drawn this frame.
static func should_draw() -> bool:
	return software and pointer_shown()


## The software cursor layer is drawing the pointer (smoke, probes).
static func drawing() -> bool:
	return _overlay != null and is_instance_valid(_overlay) and _overlay.visible \
		and _overlay.pointer.visible


static func overlay() -> Overlay:
	return _overlay


static func texture() -> Texture2D:
	if _texture != null:
		return _texture
	for path: String in [PATH, FALLBACK_PATH]:
		if ResourceLoader.exists(path):
			var loaded := load(path) as Texture2D
			if loaded != null:
				_texture = loaded
				return _texture
	_texture = _paint()
	return _texture


## An invisible OS cursor image (the software cursor draws instead). One
## pixel keeps alpha 1/255: Windows reads a 32-bit cursor whose alpha is all 0
## as one without alpha and falls back to its mask.
static func blank_texture() -> Texture2D:
	if _blank == null:
		var img := Image.create(BLANK_SIZE, BLANK_SIZE, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		img.set_pixel(0, 0, Color8(0, 0, 0, 1))
		_blank = ImageTexture.create_from_image(img)
	return _blank


## Drops the cursor images before the engine shuts down (static textures
## outliving the RenderingServer log errors at exit).
static func release() -> void:
	if _applied and DisplayServer.get_name() != "headless":
		for shape: int in SHAPE_COUNT:
			Input.set_custom_mouse_cursor(null, shape as Input.CursorShape)
	_applied = false
	_texture = null
	_blank = null


static func _paint() -> Texture2D:
	var src_w := ROWS[0].length()
	var src_h := ROWS.size()
	var img := Image.create(src_w * SCALE, src_h * SCALE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for y in src_h:
		var row := ROWS[y]
		for x in src_w:
			var ch := row[x]
			if ch == " ":
				continue
			var color := Color.BLACK if ch == "X" else FILL
			for dy in SCALE:
				for dx in SCALE:
					img.set_pixel(x * SCALE + dx, y * SCALE + dy, color)
	return ImageTexture.create_from_image(img)


## The software cursor: [method GameCursor.texture] on top of everything,
## following the mouse every frame while [method GameCursor.should_draw]. Runs
## last in the frame (and while paused) so it reads the freshest position.
class Overlay extends CanvasLayer:
	var pointer: TextureRect

	func _init() -> void:
		layer = LAYER
		process_mode = Node.PROCESS_MODE_ALWAYS
		process_priority = 1 << 20
		pointer = TextureRect.new()
		pointer.name = "Pointer"
		pointer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pointer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		pointer.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pointer.stretch_mode = TextureRect.STRETCH_SCALE
		pointer.visible = false
		add_child(pointer)

	func _ready() -> void:
		pointer.texture = GameCursor.texture()

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE:
			if is_instance_valid(pointer):
				pointer.texture = null
			GameCursor.release()

	func _process(_delta: float) -> void:
		GameCursor.sync()
		var draw := GameCursor.should_draw()
		if pointer.visible != draw:
			pointer.visible = draw
		if draw:
			place()

	## Puts the pointer on the mouse, one image pixel per window pixel (two at
	## 4K) whatever the UI scale or stretch.
	func place() -> void:
		var vp := get_viewport()
		if vp == null or pointer.texture == null:
			return
		var stretch := vp.get_final_transform().get_scale().x if vp is Window else 1.0
		if stretch <= 0.0:
			stretch = 1.0
		var window_h := float(DisplayServer.window_get_size().y) if DisplayServer.get_name() != "headless" \
			else vp.get_visible_rect().size.y * stretch
		var px := maxf(1.0, roundf(window_h / PX_PER_HEIGHT)) / stretch
		pointer.size = pointer.texture.get_size() * px
		pointer.position = vp.get_mouse_position() - HOTSPOT * px


## The display server never changes in a run: read its name once (asked
## every frame, and each read built a new String).
static func _headless() -> bool:
	if _headless_state < 0:
		_headless_state = 1 if DisplayServer.get_name() == "headless" else 0
	return _headless_state == 1


static var _headless_state := -1
