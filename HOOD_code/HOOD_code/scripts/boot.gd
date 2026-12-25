extends Node

## Application root.
##
## Renders the 3D world into a low-resolution SubViewport (that is where the
## PSX chunkiness comes from) and draws the UI on a separate full-resolution
## CanvasLayer above it, so text stays crisp while the world stays retro.

const WORLD_SCENE := "res://scenes/world/brookhatten_world.tscn"
const POST_SHADER := "res://shaders/psx_post.gdshader"
const SMOKE_TEST_TIMEOUT := 3600
## The threaded world load is given up after this many seconds without progress.
const LOAD_STALL_SECONDS := 12.0
## The boot intro is skipped when it has not ended after this long (it runs
## [constant BootIntro.TOTAL] seconds).
const INTRO_WAIT_SECONDS := 20.0
## The worker instancing the title world is given up on after this long, and
## the world is instanced on the main thread instead.
const INSTANCE_STALL_SECONDS := 120.0
## A session's own player has not shown up after this long: it is asked for
## again ([method NetManager.nudge_host]), and again every time this passes.
const PLAYER_NUDGE_SECONDS := 12.0
## ...and after this long the session is left with a message instead of a
## black screen for ever.
const PLAYER_WAIT_SECONDS := 90.0

@onready var game_view: SubViewportContainer = $GameView
@onready var viewport: SubViewport = $GameView/Viewport
@onready var ui_root: Control = $UILayer/UIRoot
@onready var hud: Control = $UILayer/UIRoot/Hud
@onready var screen_fade: ColorRect = $FadeLayer/ScreenFade

const FADE_HOLD := 0.28
const FADE_DURATION := 1.45

## World used for the title screen and every session. `--world=<name>` on the
## command line overrides it (e.g. `--world=brookhatten_world`). Host and clients
## must load the same world.
@export_file("*.tscn") var world_scene: String = WORLD_SCENE

var _post_material: ShaderMaterial
var _world: Node = null
## Kept so rebuilding the title world after a session skips the disk load.
var _world_packed: PackedScene
var _loading: LoadingScreen
## Filled by the worker thread in [method _load_menu_world_async].
var _threaded_world: Node
## A title-screen world load is running (see _load_menu_world_async).
var _menu_loading := false
## [member _world] was built offline for the title screen (see _load_world).
var _world_offline := false
## A join from the menu (JOIN BY IP, FIND SESSIONS, a Steam invite): the
## loading card is up from the click until the player is live
## ([method _on_join_started]). 0 none, 1 connecting, 2 building the world.
var _join_phase := 0
## Bumped on every join, so an old join's timeout does nothing.
var _join_serial := 0
## A join that has not connected after this long is given up.
const JOIN_TIMEOUT_SECONDS := 40.0
## Longest the card waits for the joined player to show up.
const JOIN_LIVE_SECONDS := 60.0
## How long the title screen shows that the graphics API was switched.
const NOTICE_SECONDS := 8.0
var _health_player: Player
const LOW_HEALTH_RATIO := 0.30
var _low_health := false
var _cinematic_grade := false
## The studio card before the first loading screen ([method _start_intro]);
## null once it is done.
var _intro: BootIntro
## The new-game opening ([method play_opening]); its track plays on under
## the fade back in until [method _release_opening].
var _opening: OpeningCinematic
## Bumped when a session's world goes up ([method _load_world]) and when it
## comes down ([method _unload_world]): a reveal still awaiting (character
## pick, the fade, the opening crawl) for a session that ended meanwhile
## stops there, and never shows the HUD or fades over the title screen.
var _session_serial := 0
var _fade_tween: Tween
## The waits below as variables, so smoke can run them in a second
## ([constant INTRO_WAIT_SECONDS], [constant INSTANCE_STALL_SECONDS],
## [constant PLAYER_NUDGE_SECONDS], [constant PLAYER_WAIT_SECONDS],
## [constant JOIN_LIVE_SECONDS]).
var intro_wait_seconds := INTRO_WAIT_SECONDS
var instance_stall_seconds := INSTANCE_STALL_SECONDS
var player_nudge_seconds := PLAYER_NUDGE_SECONDS
var player_wait_seconds := PLAYER_WAIT_SECONDS
var join_live_seconds := JOIN_LIVE_SECONDS
## Shown on the title screen when a session is left because this player's
## body never came ([method _give_up_session]): the join's own line.
const NO_BODY_TEXT := "The host refused the connection or did not answer."
## Smoke: called with the reason instead of leaving the session
## ([method _give_up_session]).
var give_up_hook := Callable()


func _ready() -> void:
	get_window().title = "HOOD"
	# Steam starts the game on the project's API: switch to the saved one (and
	# run the crash guard) before anything loads.
	if GraphicsApi.boot_check(get_tree()):
		# Quitting to relaunch: draw nothing on the way out.
		($UILayer as CanvasLayer).visible = false
		return
	# A graphics driver that hangs mid-session ends the run cleanly instead
	# of a dead window logging the same error every frame.
	GraphicsApi.watch_device_loss(get_tree())
	world_scene = _resolve_world_scene()
	SaveGame.world_scene = world_scene
	ui_root.theme = UITheme.get_theme()
	UITheme.apply_tree(ui_root)
	ui_root.mouse_filter = Control.MOUSE_FILTER_IGNORE

	_setup_viewport()
	_setup_post_process()
	_apply_render_settings()
	GameConfig.render_settings_changed.connect(_apply_render_settings)
	_apply_ui_scale()
	GameConfig.ui_scale_changed.connect(func(_k: float) -> void: _apply_ui_scale())
	UIManager.local_player_changed.connect(_on_local_player_health)

	Net.session_started.connect(_load_world)
	Net.session_ended.connect(_unload_world)
	Net.join_started.connect(_on_join_started)
	Net.connection_failed.connect(_on_join_failed)
	SaveGame.household_wiped.connect(_on_household_wiped)

	_loading = LoadingScreen.new()
	_loading.name = "LoadingScreen"
	add_child(_loading)

	hud.visible = false
	_set_fade(0.0, false)
	UIManager.set_gameplay_active(false)
	var menu := UIManager.find_window(&"main_menu") as MainMenu
	if menu != null:
		menu.office_shown.connect(_on_menu_office)
	# Windows register themselves during _ready, so wait one frame.
	call_deferred("_open_menu")


func _open_menu() -> void:
	if OS.is_debug_build() and Array(OS.get_cmdline_user_args()).any(func(arg: String) -> bool:
			return arg.begins_with("--menu-join=")):
		var joiner := Node.new()
		joiner.name = "MenuJoinProbe"
		joiner.set_script(load("res://tools/menu_join_probe.gd"))
		add_child(joiner)
	if OS.is_debug_build() and Array(OS.get_cmdline_user_args()).any(func(arg: String) -> bool:
			return arg.begins_with("--probe-menu")):
		# The hitch probe starts SOLO from the title screen, as a player does
		# (the session keeps the title-screen world).
		var menu_probe := Node.new()
		menu_probe.name = "HitchProbe"
		menu_probe.set_script(load("res://tools/hitch_probe.gd"))
		add_child(menu_probe)
	if _handle_autostart():
		return
	if OS.is_debug_build() and OS.get_cmdline_user_args().has("--join-during-load"):
		# What a Steam invite at launch does: the session goes live while the
		# title-screen world is still loading.
		get_tree().create_timer(1.0).timeout.connect(func() -> void:
			Net.join_game("127.0.0.1", _arg_port()))
	_start_intro()
	await _load_menu_world_async()
	# A session that went live during the load already built its world (see
	# _load_world): no title menu over it. A join takes the card down itself
	# once the player is live.
	if Net.is_online():
		if _join_phase == 0:
			await _loading.finish()
		return
	_arm_menu_fly_in()
	UIManager.open(&"main_menu")
	GraphicsApi.clear_flag()
	_title_done()
	await _loading.finish()
	# Once, after the graphics API was switched for the player at start-up.
	var notice := GameConfig.take_graphics_notice()
	if notice != "":
		UIManager.toast(notice, UIManager.ToastKind.WARN, NOTICE_SECONDS)


## The studio card ([BootIntro]) on a normal start, before the first loading
## screen. A Steam invite consumed at launch (the join card is already up) or
## a session already live skips it; a graphics API restart from Settings
## passes [constant BootIntro.SKIP_ARG] (the first start's relaunch onto the
## saved API quit before anything showed, so that start plays it).
func _start_intro() -> void:
	if _join_phase != 0 or Net.is_online() or not BootIntro.should_play(get_tree()):
		return
	_intro = BootIntro.new()
	_intro.name = "BootIntro"
	_intro.loading = _loading
	_intro.finished.connect(func() -> void:
		if OS.is_debug_build():
			print("[Boot] intro done, worst frame %.0f ms" % _intro.worst_frame_ms)
		_intro = null)
	add_child(_intro)


func _arg_port() -> int:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--port="):
			return arg.get_slice("=", 1).to_int()
	return Net.DEFAULT_PORT


## Command line shortcuts so you can launch straight into a session:
##   --solo            start a single player listen server
##   --host            start a listen server with open slots
##   --join=127.0.0.1  connect to a host
##   --port=27015      override the port for any of the above
##   --smoke-test      run the automated gameplay check, then exit
##   --no-save         never read or write the household (test sessions)
##   --net-probe=host|a|b  co-op check across real peers (tools/net_probe.gd,
##                     debug builds only; pair with --no-save and --account-id=)
##   --hitch-probe[=walk|run|drive]  walk-around frame-time probe (tools/hitch_probe.gd,
##                     debug builds only; pair with --solo --no-save, or with
##                     --probe-menu instead of --solo to start SOLO from the title)
##   --perf-bench[=<spot>]  sustained frame-time / network benchmark for a host or a
##                     client (tools/hitch_probe.gd, debug builds only)
##   --world=<name>    load scenes/world/<name>_world.tscn or <name>.tscn (or any res://
##                     path; the default is brookhatten_world.tscn)
##   --join-during-load  (debug builds, no autostart flag) join 127.0.0.1:--port a
##                     second into the title-screen load, like a Steam invite at launch
##   --menu-join=<s>   (debug builds) idle on the title screen, then join like JOIN BY
##                     IP; --menu-rejoins=N leaves and joins again; with --join= only
##                     the world census (tools/menu_join_probe.gd)
##   --gfx-relaunch=<api>  set by the game on its own graphics API restart: this
##                     start never relaunches again; --gfx-failed=<api> adds the
##                     title notice ([GraphicsApi])
func _resolve_world_scene() -> String:
	var chosen := world_scene if world_scene != "" else WORLD_SCENE
	for arg: String in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if not arg.begins_with("--world="):
			continue
		var value := arg.split("=")[1].strip_edges()
		var candidates: Array = [value]
		if not value.begins_with("res://"):
			candidates = ["res://scenes/world/%s_world.tscn" % value, "res://scenes/world/%s.tscn" % value]
		var found := ""
		for candidate: String in candidates:
			if ResourceLoader.exists(candidate):
				found = candidate
				break
		if found == "":
			push_warning("Boot: no world scene for --world=%s, using %s" % [value, chosen])
		else:
			chosen = found
	return chosen


func _handle_autostart() -> bool:
	var args := OS.get_cmdline_user_args() + OS.get_cmdline_args()
	var port := Net.DEFAULT_PORT
	var join_address := ""
	var mode := ""
	var smoke_test := false
	var no_save := false
	var probe_role := ""
	var hitch_probe := false

	for arg: String in args:
		if arg == "--smoke-test":
			mode = "solo"
			smoke_test = true
			SaveGame.enabled = false
		elif arg == "--no-save":
			no_save = true
			SaveGame.enabled = false
		elif arg.begins_with("--net-probe=") and OS.is_debug_build():
			probe_role = arg.get_slice("=", 1)
		elif (arg.begins_with("--hitch-probe") or arg.begins_with("--perf-bench")) \
				and OS.is_debug_build():
			hitch_probe = true
		elif arg == "--solo":
			mode = "solo"
		elif arg == "--host":
			mode = "host"
		elif arg.begins_with("--join="):
			mode = "join"
			join_address = arg.split("=")[1]
		elif arg.begins_with("--port="):
			port = arg.split("=")[1].to_int()

	var started := false
	match mode:
		"solo":
			if not smoke_test and not no_save:
				SaveGame.ensure_autostart_slot()
			started = Net.host_game(port, 1, GameConfig.player_name)
			Net.solo_session = started
		"host":
			if not no_save:
				SaveGame.ensure_autostart_slot()
			started = Net.host_game(port, Net.MAX_PLAYERS, GameConfig.player_name)
		"join":
			started = Net.join_game(join_address, port, GameConfig.player_name)

	if probe_role != "" and started:
		var probe := Node.new()
		probe.name = "NetProbe"
		probe.set_script(load("res://tools/net_probe.gd"))
		probe.set(&"role", probe_role)
		add_child(probe)

	if hitch_probe and started:
		var hitch := Node.new()
		hitch.name = "HitchProbe"
		hitch.set_script(load("res://tools/hitch_probe.gd"))
		add_child(hitch)

	if smoke_test:
		if not started:
			printerr("Smoke test could not start a session: ", Net.last_error)
			get_tree().quit(1)
			return true
		# Watchdog: a broken test must never leave a headless process running.
		# Real seconds: a section that speeds game time up
		# (`_test_shop_customers_long`) must not eat the budget.
		get_tree().create_timer(SMOKE_TEST_TIMEOUT, true, false, true).timeout.connect(func() -> void:
			printerr("Smoke test exceeded %d seconds." % SMOKE_TEST_TIMEOUT)
			get_tree().quit(1))
		var test := Node.new()
		test.set_script(load("res://tools/smoke_test.gd"))
		add_child(test)
	return started


func _setup_viewport() -> void:
	game_view.stretch = true
	game_view.focus_mode = Control.FOCUS_NONE
	game_view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport.own_world_3d = true
	viewport.transparent_bg = false
	viewport.handle_input_locally = true
	viewport.msaa_3d = Viewport.MSAA_DISABLED
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	viewport.use_taa = false
	viewport.use_debanding = false
	viewport.positional_shadow_atlas_size = 1024
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.audio_listener_enable_3d = true


func _setup_post_process() -> void:
	_post_material = ShaderMaterial.new()
	_post_material.shader = load(POST_SHADER) as Shader
	game_view.material = _post_material


func _apply_render_settings() -> void:
	game_view.stretch_shrink = maxi(GameConfig.pixel_shrink, 1)
	if _post_material != null:
		_post_material.set_shader_parameter(&"color_levels", GameConfig.COLOR_LEVELS)
		_post_material.set_shader_parameter(&"enable_dither", GameConfig.dither_enabled)


## Settings > UI Scale scales the root window's canvas ([member
## GameConfig.ui_scale]), and with it [member game_view]'s size, which sets
## the 3D view's resolution. The view is laid out [param k] times as big and
## drawn 1 / k times as big, so it still covers the window and the world keeps
## rendering at window / Pixelation, whatever the UI scale.
func _apply_ui_scale() -> void:
	var k := GameConfig.ui_scale
	game_view.anchor_right = k
	game_view.anchor_bottom = k
	game_view.scale = Vector2.ONE / k


func _on_local_player_health(player: Node) -> void:
	if _health_player != null and is_instance_valid(_health_player) \
			and _health_player.health_changed.is_connected(_on_player_health):
		_health_player.health_changed.disconnect(_on_player_health)
	_health_player = player as Player
	if _health_player == null:
		_set_low_health(false)
		return
	if not _health_player.health_changed.is_connected(_on_player_health):
		_health_player.health_changed.connect(_on_player_health)
	_on_player_health(_health_player.health, _health_player.max_health)


func _on_player_health(current: float, maximum: float) -> void:
	_set_low_health(current / maxf(maximum, 1.0) <= LOW_HEALTH_RATIO)


func _set_low_health(on: bool) -> void:
	_low_health = on
	if _post_material == null:
		return
	var show := on and not _cinematic_grade
	_post_material.set_shader_parameter(&"low_health", 1.0 if show else 0.0)


## Cinematics (the heist summary) show the world in colour even when the
## local player is hurt.
func set_cinematic_grade(on: bool) -> void:
	_cinematic_grade = on
	_set_low_health(_low_health)


# --------------------------------------------------------------------------
# World lifecycle
# --------------------------------------------------------------------------

## Title-screen world behind the [LoadingScreen]: the scene loads and
## instantiates on worker threads so the card stays responsive; only
## adding it to the tree (every `_ready`) runs on the main thread. The
## caller opens the menu and then awaits `_loading.finish()`.
func _load_menu_world_async() -> void:
	# One load at a time: leaving a session while a launch-time load still
	# runs waits for it instead of building a second city next to it.
	while _menu_loading:
		await get_tree().process_frame
	if _world != null:
		return
	_menu_loading = true
	await _build_menu_world()
	_menu_loading = false


## A session can go live while this runs (a Steam invite at launch, a join
## from the overlay): [method _load_world] then builds the world itself, and
## this load must not add a second one. Two cities on a client doubled every
## node and body (Jolt ran out of bodies) and sent the host thousands of
## requests for nodes it never had (the likely cause of a slow first join from
## a Steam invite; repro: --join-during-load).
func _build_menu_world() -> void:
	# Headless (dummy renderer): its mesh / material / texture RID owners are
	# not thread safe, so a worker building the world while the main thread
	# makes a character's materials handed out one RID twice ("Initializing
	# already initialized RID"). Load and instance on the main thread there.
	var on_main := DisplayServer.get_name() == "headless"
	var requested := false
	LoadTrace.begin("title")
	if _intro != null:
		# The scene loads on its loader thread while the intro plays; nothing
		# heavy runs on the main thread until it is done (or skipped). The
		# intro brings the card up as it ends.
		if _world_packed == null and not on_main:
			requested = ResourceLoader.load_threaded_request(world_scene, "PackedScene", false) == OK
		LoadTrace.stage("boot intro")
		var intro_waited := 0.0
		while _intro != null:
			await get_tree().process_frame
			intro_waited += get_process_delta_time()
			if intro_waited > intro_wait_seconds and _intro != null:
				# It never said it was done: the load must not wait on a card.
				LoadTrace.gave_up("the boot intro did not end after %d s, skipping it" % roundi(intro_wait_seconds))
				var stuck := _intro
				stuck.skip(true)
				# Its `finished` clears _intro; a card too broken to say so
				# is dropped here.
				if _intro == stuck:
					_intro = null
					stuck.queue_free()
	_loading.begin()
	_loading.set_status("Loading the city")
	LoadTrace.stage("loading the city scene", "cached" if _world_packed != null else ("threaded" if not on_main else "main thread"))
	# Two frames so the black card is on screen before any heavy work.
	await get_tree().process_frame
	await get_tree().process_frame
	if _world_packed == null and on_main:
		_world_packed = ResourceLoader.load(world_scene, "PackedScene") as PackedScene
	if _world_packed == null:
		# One loader thread: sub-threads can deadlock the threaded load (the
		# bar then hangs near 27 % forever, seen in the editor).
		if not requested and ResourceLoader.load_threaded_request(world_scene, "PackedScene", false) != OK:
			push_error("Boot: could not start loading %s" % world_scene)
			return
		var progress: Array = []
		var last := -1.0
		var stalled := 0.0
		var gave_up := false
		while true:
			var status := ResourceLoader.load_threaded_get_status(world_scene, progress)
			if status != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				break
			var now := float(progress[0]) if not progress.is_empty() else 0.0
			if now > last + 0.0001:
				last = now
				stalled = 0.0
			else:
				stalled += get_process_delta_time()
			if stalled > LOAD_STALL_SECONDS:
				gave_up = true
				break
			_loading.set_progress(0.3 * now)
			await get_tree().process_frame
		if gave_up:
			# The threaded load stopped moving: load it here instead, apart
			# from the stuck request's cache entry.
			LoadTrace.gave_up("threaded load of %s stalled at %d %% for %d s, loading it directly" \
				% [world_scene, roundi(last * 100.0), roundi(LOAD_STALL_SECONDS)])
			_loading.set_status("Loading the city (slow path)")
			await _loading.settle()
			_world_packed = ResourceLoader.load(world_scene, "PackedScene",
				ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
		else:
			_world_packed = ResourceLoader.load_threaded_get(world_scene) as PackedScene
		if _world_packed == null:
			# A failed threaded load leaves nothing: one direct try before
			# the title screen comes up with no city behind it.
			LoadTrace.gave_up("threaded load of %s failed, loading it directly" % world_scene)
			_world_packed = ResourceLoader.load(world_scene, "PackedScene",
				ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
		if _world_packed == null:
			push_error("Boot: could not load %s" % world_scene)
			LoadTrace.stage("failed: the city scene did not load")
			return
	if _world != null:
		LoadTrace.stage("a session built the world meanwhile")
		return
	_loading.set_progress(0.3)
	LoadTrace.stage("instancing the city", "main thread" if on_main else "worker thread")
	_threaded_world = null
	var packed := _world_packed
	if on_main:
		_threaded_world = packed.instantiate()
	else:
		# The worker writes into its own box: one that is given up on must
		# not hand a second city over later.
		var box: Array[Node] = [null]
		var task := WorkerThreadPool.add_task(func() -> void:
			box[0] = packed.instantiate())
		# No progress report from instantiate: creep towards 45 % meanwhile.
		var creep := 0.3
		var waited := 0.0
		while not WorkerThreadPool.is_task_completed(task) and waited < instance_stall_seconds:
			creep = minf(0.45, creep + get_process_delta_time() * 0.1)
			_loading.set_progress(creep)
			await get_tree().process_frame
			waited += get_process_delta_time()
		if WorkerThreadPool.is_task_completed(task):
			WorkerThreadPool.wait_for_task_completion(task)
			_threaded_world = box[0]
		else:
			LoadTrace.gave_up("the worker instancing the city did not finish in %d s, instancing it here" % roundi(instance_stall_seconds))
			_loading.set_status("Loading the city (slow path)")
			await _loading.settle()
			_threaded_world = packed.instantiate()
	if _threaded_world == null:
		push_error("Boot: could not instantiate %s" % world_scene)
		LoadTrace.stage("failed: the city did not instance")
		return
	# Entering the tree runs every `_ready` on the main thread, so the card
	# cannot animate for a few seconds. Show the step name first.
	_loading.set_progress(0.5)
	_loading.set_status("Building the neighbourhood")
	if _world == null:
		await _loading.settle()
	if _world != null:
		# The session's world went in meanwhile: this copy never enters the tree.
		_threaded_world.free()
		_threaded_world = null
		LoadTrace.stage("a session built the world meanwhile")
		return
	LoadTrace.stage("entering the tree")
	_world = _threaded_world
	_threaded_world = null
	_world.name = "World"
	_world_offline = multiplayer.multiplayer_peer == null \
		or multiplayer.multiplayer_peer is OfflineMultiplayerPeer
	viewport.add_child(_world)
	# The first frames compile shaders and run deferred setup.
	_loading.set_progress(0.85)
	_loading.set_status("Warming up")
	LoadTrace.stage("warming up")
	await _loading.settle()
	for i in 3:
		await get_tree().process_frame
	LoadTrace.stage("title world up")


func _instantiate_world() -> bool:
	if _world_packed == null:
		_world_packed = load(world_scene) as PackedScene
	var packed := _world_packed
	if packed == null:
		push_error("Boot: could not load %s" % world_scene)
		return false
	_world = packed.instantiate()
	_world.name = "World"
	viewport.add_child(_world)
	return true


func _clear_world() -> void:
	if _world == null:
		return
	_world.queue_free()
	_world = null
	_world_offline = false


## Out of the tree at once: with queue_free alone the name "World" would still
## be taken when the copy that replaces it goes in this frame.
func _drop_world_now() -> void:
	viewport.remove_child(_world)
	_world.queue_free()
	_world = null
	_world_offline = false


func _load_world() -> void:
	# Cover the menu-to-play cut. The fade is visual only — returning players
	# get mouse capture and movement as soon as the session is live.
	_set_fade(1.0, false)
	# A client never plays in the title-screen world. It was built offline,
	# where this machine is the server, so everything that picks its side in
	# _ready took the host's: the 74 parked cars and ~1150 bags and props stay
	# live rigid bodies, and a car the real host has moved can never settle on
	# its pose, so every parked car stayed awake (client tick 2.8 -> 6 ms; the
	# likely cause of a laptop's ~10 fps first join). Doors, drawers, storage
	# and props also never asked the host for their state. A fresh copy is built here,
	# inside the connect callback, so the host's first spawn packets still
	# find their spawners (what --join has always done). The host keeps the
	# title world: offline it already was peer 1.
	_session_serial += 1
	var serial := _session_serial
	var joining := _join_phase != 0 and not Net.is_server()
	if LoadTrace.flow != "join" or Net.is_server():
		LoadTrace.begin("host" if Net.is_server() else "join")
	if joining:
		# Connected. The build below holds the card still for a few seconds,
		# then the usual steps run until this player is live.
		_join_phase = 2
		_loading.offer_cancel(Callable())
		_loading.set_progress(0.3)
		_loading.set_status("Building the neighbourhood")
	var rebuild := _world != null and _world_offline and not Net.is_server()
	LoadTrace.stage("session started", "%s, the world is %s" % ["host" if Net.is_server() else "client",
		"built now" if _world == null or rebuild else "the title screen's"])
	if rebuild:
		_drop_world_now()
	if _world == null:
		if not _instantiate_world():
			LoadTrace.stage("failed: the city did not instance")
			if joining:
				_end_join_card(false)
			_give_up_session("The city could not be loaded.")
			return
	LoadTrace.stage("world in the tree")
	if WorldRuntime.current != null:
		WorldRuntime.current.begin_session()
	elif _world != null and _world.has_method(&"begin_session"):
		_world.call(&"begin_session")
	hud.visible = false
	if get_viewport() != null:
		get_viewport().gui_release_focus()
	# Clicking Play can leave the cursor visible until the next frame.
	call_deferred("_ensure_play_focus")
	if joining:
		await _finish_join_card()
	if not _session_live(serial):
		return
	await _play_character_select(serial)
	if not _session_live(serial):
		return
	LoadTrace.stage("player up, revealing")
	await _reveal_play(serial)
	GraphicsApi.clear_flag()
	if _session_live(serial):
		LoadTrace.stage("in play")
		LoadTrace.done()


## A session that cannot go on (no city, no body from the host): back to the
## title screen with [param why] in the log and on the menu, never a black
## screen that waits for ever.
func _give_up_session(why: String) -> void:
	LoadTrace.gave_up(why)
	if give_up_hook.is_valid():
		give_up_hook.call(why)
	elif Net.is_online():
		Net.leave(why)


# --------------------------------------------------------------------------
# Joining: the loading card from the click until the player is live
# --------------------------------------------------------------------------

## JOIN BY IP's CONNECT, a FIND SESSIONS row or a Steam invite: the card goes
## up at once ("CONNECTING..."). Connected, [method _load_world] builds the
## world under it; a failure or [constant JOIN_TIMEOUT_SECONDS] without an
## answer takes it down and the menu shows why ([MenuPlayWindow]).
func _on_join_started() -> void:
	# The join card shows at once.
	if _intro != null:
		_intro.skip(true)
	_join_phase = 1
	_join_serial += 1
	var serial := _join_serial
	LoadTrace.begin("join")
	LoadTrace.stage("connecting")
	_loading.begin()
	_loading.set_status("Connecting")
	_loading.creep_to(0.25)
	# Esc gives up waiting (back to the menu, no error line).
	_loading.offer_cancel(func() -> void:
		if _join_phase == 1 and serial == _join_serial:
			Net.give_up_join(""))
	get_tree().create_timer(JOIN_TIMEOUT_SECONDS).timeout.connect(func() -> void:
		if _join_phase == 1 and serial == _join_serial:
			LoadTrace.gave_up("no answer from the host after %d s, giving up the join" % roundi(JOIN_TIMEOUT_SECONDS))
			Net.give_up_join())


func _on_join_failed(_reason: String) -> void:
	if _join_phase == 1:
		_end_join_card(false)


## Waits until this player is live (or a new tenant has to make a look first),
## then fills the card and fades it out. A drop meanwhile leaves the card to
## [method _unload_world].
func _finish_join_card() -> void:
	var serial := _join_serial
	_loading.set_progress(0.6)
	_loading.creep_to(0.95)
	LoadTrace.stage("waiting for the host to spawn this player")
	var waited := 0.0
	var nudge_at := player_nudge_seconds
	while Net.is_online() and serial == _join_serial and waited < join_live_seconds \
			and UIManager.local_player == null \
			and not (WorldRuntime.current != null and WorldRuntime.current.needs_local_character()):
		await get_tree().process_frame
		waited += get_process_delta_time()
		if waited >= nudge_at:
			# The "ready" or the host's answer may never have landed (the
			# host was still loading, a version re-check that did not come
			# back): ask again, the host answers a repeat safely.
			nudge_at += player_nudge_seconds
			LoadTrace.stage("still no body after %d s, asking the host again" % roundi(waited))
			Net.nudge_host()
	if serial != _join_serial or not Net.is_online():
		return
	if UIManager.local_player == null \
			and not (WorldRuntime.current != null and WorldRuntime.current.needs_local_character()):
		# The host never put this player in the world: the card must not sit
		# at 95 % (and then a black screen) for ever.
		_end_join_card(false)
		_give_up_session(NO_BODY_TEXT)
		return
	LoadTrace.stage("player live" if UIManager.local_player != null else "the host asked for a character")
	await _end_join_card(true)


## [param live]: fill the bar and fade; otherwise the card just goes. While
## the title-screen world still loads (a Steam invite at launch) that load
## keeps the card.
func _end_join_card(live: bool) -> void:
	_join_phase = 0
	_join_serial += 1
	_loading.offer_cancel(Callable())
	if _menu_loading:
		return
	if live:
		await _loading.finish()
	else:
		_loading.cancel()


func _on_household_wiped() -> void:
	if _world == null:
		return
	if DisplayServer.get_name() == "headless":
		return
	_replay_opening()


func _replay_opening() -> void:
	var serial := _session_serial
	UIManager.close_all()
	hud.visible = false
	_set_fade(1.0, false)
	await _play_character_select()
	if not _session_live(serial):
		return
	await _reveal_play(serial)


func _play_character_select(serial: int = -1) -> void:
	if serial < 0:
		serial = _session_serial
	if not SaveGame.enabled:
		return
	# Host either spawns us with a saved look or asks this machine to build one
	# before the body exists. Joining clients wait for that RPC.
	LoadTrace.stage("waiting for this player's body")
	if not await _wait_for_player(serial, true):
		return
	if not CharacterCatalog.should_pick() \
			and (WorldRuntime.current == null or not WorldRuntime.current.needs_local_character()):
		await _wait_for_player(serial, false)
		return
	LoadTrace.stage("character creator")
	UIManager.set_cinematic(true)
	_set_fade(1.0, true)
	UIManager.open(&"character_creator")
	var picker := UIManager.find_window(&"character_creator") as JuicyWindow
	if picker != null and picker.is_open:
		await picker.closed
	if serial != _session_serial:
		return
	LoadTrace.stage("character made, waiting for the body")
	await _wait_for_player(serial, false)


## Waits for this machine's player ([member UIManager.local_player]); with
## [param or_creator] it also ends when the host asks for a character first.
## Every [member player_nudge_seconds] without one it is asked for again
## ([method NetManager.nudge_host]: a host spawns its own, a client asks the
## host), and after [member player_wait_seconds] the session is left with a
## message. False when the session ended or was given up.
func _wait_for_player(serial: int, or_creator: bool) -> bool:
	var waited := 0.0
	var nudge_at := player_nudge_seconds
	while serial == _session_serial and Net.is_online() and UIManager.local_player == null:
		var world := WorldRuntime.current
		if or_creator and (world == null or world.needs_local_character()):
			return true
		await get_tree().process_frame
		waited += get_process_delta_time()
		if waited >= player_wait_seconds:
			_give_up_session(NO_BODY_TEXT)
			return false
		if waited >= nudge_at:
			nudge_at += player_nudge_seconds
			LoadTrace.stage("still no body after %d s, asking again" % roundi(waited))
			Net.nudge_host()
	return serial == _session_serial and Net.is_online()


## New games stay black through character select, then play the opening
## ([method play_opening]). A loaded save captures look/move immediately; the
## black fade is only a picture on top. A new game whose opening is off
## (smoke, `--no-save`, `--no-intro`, headless) hands over as soon as the
## host stands at the spawn ([method _hand_off_new_game]).
func _reveal_play(serial: int) -> void:
	if TutorialScript.should_play_intro():
		await play_opening(serial)
		return
	_ensure_play_focus()
	await _fade_from_black()
	_show_hud(serial)
	# The story's clock (Tino's call 2 s on) starts once the player sees
	# the world and has control, never under the black.
	if Net.is_server() and not SaveGame.intro_seen:
		await _hand_off_when_placed(serial)


## How many times this process told [QuestLog] a new game's opening was over
## (smoke reads it).
static var intro_handoffs := 0
## Longest a new game without the opening waits for the host's body.
const HANDOFF_WAIT := 15.0


## The new game is in play on the host (the opening played, was skipped or
## is off): once per new game ([member SaveGame.intro_seen] flips here, and
## is saved), [method QuestLog.on_new_game_intro_finished] starts the story.
## Never on a client.
func _hand_off_new_game() -> void:
	if not Net.is_server() or SaveGame.intro_seen:
		return
	SaveGame.mark_intro_seen()
	intro_handoffs += 1
	print("[Boot] new game in play: handing over to the story")
	if QuestLog != null and QuestLog.has_method(&"on_new_game_intro_finished"):
		QuestLog.call(&"on_new_game_intro_finished")


## Without the opening: hands over once the host's body is up (at the spawn).
func _hand_off_when_placed(serial: int) -> void:
	var waited := 0.0
	while UIManager.local_player == null and waited < HANDOFF_WAIT and serial == _session_serial:
		await get_tree().process_frame
		waited += get_process_delta_time()
	if serial != _session_serial or UIManager.local_player == null:
		return
	_hand_off_new_game()


## True while the session [param serial] was handed out for is still the one
## in play ([member _session_serial]).
func _session_live(serial: int) -> bool:
	return serial == _session_serial and Net.is_online()


## The HUD comes up for play: only for the session still in play, never over
## the title screen ([method _session_live]).
func _show_hud(serial: int) -> void:
	if _session_live(serial) and UIManager.gameplay_active:
		hud.visible = true


## The new-game opening: the taxi drop-off at the spawn ([OpeningCinematic],
## its track from the start) ends on black with the player in first person;
## the story takes over ([method _hand_off_new_game]) and the world fades in
## with control back while the track fades out. Local to this machine.
func play_opening(serial: int = -1) -> void:
	if serial < 0:
		serial = _session_serial
	UIManager.set_cinematic(true)
	_set_fade(1.0, true)
	hud.visible = false
	_release_opening(0.0)
	_opening = OpeningCinematic.new()
	add_child(_opening)
	# The cinematic's own black takes over from the fade.
	_set_fade(0.0, false)
	var cinematic := _opening
	await cinematic.play()
	if not is_instance_valid(cinematic) or cinematic != _opening:
		# Released meanwhile: the session ended.
		return
	_set_fade(1.0, true)
	if not _session_live(serial):
		return
	# Control comes back with the fade in. (Not [method _ensure_play_focus]:
	# it waits while the intro is unseen, and the hand-off that marks it seen
	# now comes after the fade.)
	UIManager.set_cinematic(false)
	_show_hud(serial)
	_release_opening(FADE_HOLD + FADE_DURATION)
	await _fade_from_black()
	# In first person with control and the picture up: only now does the
	# story start counting (Tino's call rings 2 s later), so the phone never
	# rings over the cinematic or the black.
	if _session_live(serial):
		_hand_off_new_game()


## Fades the opening's track out over [param seconds] (0: at once).
func _release_opening(seconds: float) -> void:
	if _opening != null and is_instance_valid(_opening):
		_opening.release(seconds)
	_opening = null


func _ensure_play_focus() -> void:
	if TutorialScript.should_play_intro():
		return
	if CharacterCatalog.should_pick():
		return
	UIManager.set_cinematic(false)


func _set_fade(alpha: float, block_input: bool) -> void:
	if screen_fade == null:
		return
	screen_fade.visible = alpha > 0.001
	var color := screen_fade.color
	color.a = alpha
	screen_fade.color = color
	screen_fade.mouse_filter = Control.MOUSE_FILTER_STOP if block_input and alpha > 0.001 \
		else Control.MOUSE_FILTER_IGNORE


func _fade_from_black() -> void:
	if not SaveGame.enabled:
		_set_fade(0.0, false)
		return
	var serial := _session_serial
	_set_fade(1.0, false)
	if FADE_HOLD > 0.0:
		await get_tree().create_timer(FADE_HOLD).timeout
	if serial != _session_serial:
		return
	_fade_tween = create_tween()
	_fade_tween.tween_method(_fade_alpha, 1.0, 0.0, FADE_DURATION)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	await _fade_tween.finished
	_fade_tween = null
	_set_fade(0.0, false)


func _fade_alpha(alpha: float) -> void:
	_set_fade(alpha, false)


func _unload_world(_reason: String) -> void:
	_session_serial += 1
	# A reveal fade still running: no black over the title screen.
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
		_fade_tween = null
	# A join that dropped while building: this path owns the card now.
	_join_phase = 0
	_join_serial += 1
	# The pause menu's Leave already put the card up before saving.
	if not _loading.is_active():
		_loading.begin()
		await get_tree().process_frame
	UIManager.set_gameplay_active(false)
	UIManager.set_cinematic(false)
	UIManager.close_all()
	hud.visible = false
	_set_fade(0.0, false)
	_release_opening(0.0)
	_clear_world()
	await get_tree().process_frame
	await _load_menu_world_async()
	if Net.is_online():
		# Rejoined while the title-screen world was loading: that join takes
		# the card down once the player is live.
		if _join_phase == 0:
			await _loading.finish()
		return
	_arm_menu_fly_in()
	UIManager.open(&"main_menu")
	_title_done()
	await _loading.finish()


## The title screen is up over its world: the "title" load is over.
func _title_done() -> void:
	if LoadTrace.flow == "title":
		LoadTrace.stage("main menu open")
		LoadTrace.done()


## The title screen's own room ([MenuOffice], drawn by [MainMenu]) covers the
## game view: the city under it is not drawn meanwhile (it still simulates
## and sounds as before).
func _on_menu_office(on: bool) -> void:
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED if on else SubViewport.UPDATE_ALWAYS


## The office camera pushes in to the menu shot on launch and back from a game
## ([method MainMenu.arm_fly_in]); the menu's own pages never replay it.
func _arm_menu_fly_in() -> void:
	var menu := UIManager.find_window(&"main_menu") as MainMenu
	if menu != null:
		menu.arm_fly_in()
