class_name GraphicsApi
extends RefCounted

## Graphics API setting (Settings > VIDEO > Graphics API) and the start-up
## checks around it. Windows only: one export carries Vulkan and Direct3D 12,
## and the engine argument `--rendering-driver` picks one when the process
## starts, so a switch always means a restart.
##
## Steam starts the game with no driver argument, so it comes up on the
## project default (Vulkan). [Boot] calls [method boot_check] first thing: if
## the saved choice ([member GameConfig.render_driver]) is the other API, the
## game relaunches once with it, keeping every other argument (Steam's
## `+connect_lobby <id>` invite, the user args after `--`).
##
## Crash guard: a managed launch notes the API it starts with in
## [constant BOOT_FLAG_PATH]. The title menu, a live session or a clean quit
## clears it. A note still there from a launch that used the saved choice
## means that start never got that far: the choice flips to the other API and
## the title screen says so once ([member GameConfig.graphics_notice]).
##
## Device loss: when the graphics driver hangs or resets mid-session (a TDR),
## the engine keeps running and logs a present error every frame for ever (a
## black or frozen window). [method watch_device_loss] listens to the engine's
## error log ([LossWatch]) and [method on_device_lost] ends it: a host saves,
## the saved choice flips to the other API and the game restarts on it once,
## saying so on the title screen. A second loss in a row (a start carrying
## [constant LOST_ARG]) is not the API's fault: a message box and quit.
##
## The decisions are pure ([method plan_boot], [method plan_loss],
## [method launch_args], [method restart_args]), so `_test_graphics_api` covers
## them headless; [method boot_check], [method restart] and
## [method on_device_lost] make the OS calls.

const VULKAN := "vulkan"
const D3D12 := "d3d12"
const DRIVERS: Array[String] = [VULKAN, D3D12]
## Button captions.
const LABELS := {VULKAN: "VULKAN", D3D12: "DIRECTX 12"}
## In sentences.
const NAMES := {VULKAN: "Vulkan", D3D12: "DirectX 12"}
## User arg on a launch this game started itself: the API it asked for. A
## launch carrying it never relaunches again (loop guard).
const RELAUNCH_ARG := "--gfx-relaunch="
## User arg: the API whose last start failed (the crash guard's notice).
const FAILED_ARG := "--gfx-failed="
## User arg of the restart after a device loss: the API that was lost (the
## notice, and the guard against flipping back and forth).
const LOST_ARG := "--gfx-lost="
## Debug builds, user arg: log a fake device-loss error after that many
## seconds (`--gfx-fake-loss=8`; default 20), to walk the device-loss path on
## a healthy GPU.
const FAKE_LOSS_ARG := "--gfx-fake-loss"
## What a lost device reads like in the engine's errors: Vulkan's
## VK_ERROR_DEVICE_LOST, Direct3D's DXGI_ERROR_DEVICE_REMOVED / _HUNG / _RESET.
const LOSS_MARKERS: PackedStringArray = ["DEVICE_LOST", "DEVICE_REMOVED", "DEVICE_HUNG", "DEVICE_RESET"]
## The message box of a second device loss in a row.
const LOSS_ALERT := "Your graphics card stopped responding. Update its driver, then start the game again."
## Seconds between looks at [LossWatch].
const LOSS_POLL := 1.0
## "Booting with <api>" note of the current launch.
const BOOT_FLAG_PATH := "user://graphics_boot.txt"
## Steam's invite argument (the lobby id follows as its own argument).
const INVITE_ARG := "+connect_lobby"
## User arg of a RESTART NOW start: the player saw the boot intro already
## ([BootIntro]).
const NO_INTRO_ARG := "--no-intro"

## This process wrote the boot note (only it clears it).
static var _wrote_flag := false
## [method boot_check] already ran in this process.
static var _checked := false
## The engine error listener of [method watch_device_loss] (null: not watching).
static var _loss_watch: LossWatch
## [method on_device_lost] ran (once per process).
static var _loss_handled := false


## Engine error listener: remembers that an error named a lost device. The
## engine may call it from any thread, so it only sets a flag; the main
## thread reads it ([method GraphicsApi.watch_device_loss]).
class LossWatch extends Logger:
	var _mutex := Mutex.new()
	var _lost := false

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String,
			_editor_notify: bool, _error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		for marker: String in LOSS_MARKERS:
			if code.contains(marker) or rationale.contains(marker):
				_mutex.lock()
				_lost = true
				_mutex.unlock()
				return

	func lost() -> bool:
		_mutex.lock()
		var out := _lost
		_mutex.unlock()
		return out


static func sanitize(driver: String) -> String:
	var d := driver.strip_edges().to_lower()
	return d if DRIVERS.has(d) else VULKAN


static func other(driver: String) -> String:
	return D3D12 if sanitize(driver) == VULKAN else VULKAN


static func label(driver: String) -> String:
	return String(LABELS.get(driver, driver.to_upper()))


## The API this process renders with ("vulkan" / "d3d12"; something else on
## other platforms or the Compatibility renderer).
static func running() -> String:
	return RenderingServer.get_current_rendering_driver_name()


## The project's API for this platform: what a launch with no argument asks for.
static func project_default() -> String:
	var setting := "rendering/rendering_device/driver.windows"
	if not ProjectSettings.has_setting(setting):
		setting = "rendering/rendering_device/driver"
	return String(ProjectSettings.get_setting(setting, VULKAN))


static func arg_value(args: PackedStringArray, prefix: String) -> String:
	for arg: String in args:
		if arg.begins_with(prefix):
			return arg.trim_prefix(prefix).strip_edges()
	return ""


## One line for the title screen after a switch the player did not ask for.
## [param last_time]: the crash guard (that start never reached the menu), not
## the engine falling back on this start.
static func notice_text(failed: String, now: String, last_time: bool) -> String:
	return ("%s didn't start last time. Switched to %s." if last_time
		else "%s didn't start. Switched to %s.") % [NAMES.get(failed, failed), NAMES.get(now, now)]


## The title screen's line after a device loss switched the API.
static func loss_text(lost: String, now: String) -> String:
	return "%s stopped responding. Switched to %s." % [NAMES.get(lost, lost), NAMES.get(now, now)]


## An engine error line that means the graphics device is gone.
static func is_loss_text(text: String) -> bool:
	for marker: String in LOSS_MARKERS:
		if text.contains(marker):
			return true
	return false


# --------------------------------------------------------------------------
# Decisions (pure)
# --------------------------------------------------------------------------

## What to do when the device is lost while running [param now].
## Returns {restart, driver, lost}: restart on [code]driver[/code] carrying
## [constant LOST_ARG] = [code]lost[/code], or (restart false) tell the
## player and quit: this start already followed a loss, or the API is not one
## of ours.
static func plan_loss(now: String, user_args: PackedStringArray) -> Dictionary:
	if not DRIVERS.has(now) or arg_value(user_args, LOST_ARG) != "":
		return {"restart": false, "driver": now, "lost": now}
	return {"restart": true, "driver": other(now), "lost": now}


## What a managed launch does at boot. [param s] keys:
##   saved        the player's choice
##   running      the API this process came up on
##   default      the project's API ([method project_default])
##   user_args    [code]OS.get_cmdline_user_args()[/code]
##   engine_args  [code]OS.get_cmdline_args()[/code] (the engine keeps only what it
##                does not use itself, Steam's invite among them)
##   flag         API of a launch that never reached the menu ("" = none)
##   lobby        Steam's launch invite lobby (0 = none)
##   path         project folder to pass as --path ("" in an export)
## Returns {saved, relaunch, args, notice, write_flag}: the choice after the
## checks, whether to restart now with [code]args[/code], a one-time title line
## ("" = none) and the API to note as booting ("" while relaunching).
static func plan_boot(s: Dictionary) -> Dictionary:
	var saved := sanitize(String(s.get("saved", VULKAN)))
	var now := String(s.get("running", ""))
	var user_args := PackedStringArray(s.get("user_args", PackedStringArray()))
	var out := {"saved": saved, "relaunch": false, "args": PackedStringArray(), "notice": "",
		"write_flag": now if DRIVERS.has(now) else ""}
	if not DRIVERS.has(now):
		return out
	var asked := arg_value(user_args, RELAUNCH_ARG)
	if asked != "":
		# This start is our own relaunch: never relaunch again.
		var failed := arg_value(user_args, FAILED_ARG)
		if failed != "":
			out["notice"] = notice_text(failed, saved, true)
		var lost := arg_value(user_args, LOST_ARG)
		if lost != "" and sanitize(lost) != saved:
			out["notice"] = loss_text(sanitize(lost), saved)
		if now != sanitize(asked) and sanitize(asked) == saved:
			# The engine fell back on its own: the saved API does not start here.
			out["saved"] = now
			out["notice"] = notice_text(saved, now, false)
		return out
	var flag := String(s.get("flag", ""))
	var failed_last := ""
	if flag != "" and sanitize(flag) == saved:
		# The last start with the saved API never reached the menu.
		failed_last = saved
		saved = other(saved)
		out["saved"] = saved
		out["notice"] = notice_text(failed_last, saved, true)
	# Only a start on the project default can be a plain launch (Steam passes
	# no driver). On the other API it was asked for, or the engine fell back.
	if now != saved and now == sanitize(String(s.get("default", VULKAN))):
		out["relaunch"] = true
		out["notice"] = ""
		out["write_flag"] = ""
		out["args"] = launch_args(saved, PackedStringArray(s.get("engine_args", PackedStringArray())),
			user_args, String(s.get("path", "")), int(s.get("lobby", 0)), failed_last)
	return out


## Arguments for a relaunch on [param driver]: --path for an editor binary,
## the driver, the engine args as they came (Steam's invite stays; a launch
## invite only Steam's API knew is added as [code]+connect_lobby <lobby>[/code]),
## then the user args with the relaunch marker (and [param failed] or
## [param lost] for the notice).
static func launch_args(driver: String, engine_args: PackedStringArray, user_args: PackedStringArray,
		path: String, lobby: int, failed: String = "", lost: String = "") -> PackedStringArray:
	var out := PackedStringArray()
	if path != "":
		out.append_array(["--path", path])
	out.append_array(["--rendering-driver", sanitize(driver)])
	var has_invite := false
	for arg: String in engine_args:
		if arg.begins_with(INVITE_ARG):
			has_invite = true
		out.append(arg)
	if lobby > 0 and not has_invite:
		out.append_array([INVITE_ARG, str(lobby)])
	out.append("--")
	for arg: String in user_args:
		if not arg.begins_with(RELAUNCH_ARG) and not arg.begins_with(FAILED_ARG) \
				and not arg.begins_with(LOST_ARG) and not arg.begins_with(FAKE_LOSS_ARG):
			out.append(arg)
	out.append(RELAUNCH_ARG + sanitize(driver))
	if failed != "":
		out.append(FAILED_ARG + failed)
	if lost != "":
		out.append(LOST_ARG + lost)
	return out


## RESTART NOW from Settings: like [method launch_args], but the launch invite
## was already used by this process, so it is dropped. A Steam client passes
## the lobby it is in ([param lobby]) and comes back into that session. The
## player saw the boot intro already ([constant NO_INTRO_ARG]). [param lost]:
## the API a device loss took down ([method on_device_lost]).
static func restart_args(driver: String, engine_args: PackedStringArray, user_args: PackedStringArray,
		path: String, lobby: int, lost: String = "") -> PackedStringArray:
	var out := launch_args(driver, strip_invite(engine_args), user_args, path, lobby, "", lost)
	if not out.has(NO_INTRO_ARG):
		out.append(NO_INTRO_ARG)
	return out


## [param args] without Steam's `+connect_lobby <id>` (either form).
static func strip_invite(args: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	var skip_id := false
	for arg: String in args:
		if skip_id:
			skip_id = false
			if arg.is_valid_int():
				continue
		if arg == INVITE_ARG:
			skip_id = true
			continue
		if arg.begins_with(INVITE_ARG):
			continue
		out.append(arg)
	return out


# --------------------------------------------------------------------------
# OS side
# --------------------------------------------------------------------------

## Start-up switch and crash guard apply to a real game window on Windows
## running Vulkan or D3D12: not headless runs, not tool scripts
## (`--script`), not a run under the editor's debugger, not a windowed
## `--smoke-test` (a relaunch onto the saved API loses the run's log).
static func managed(tree: SceneTree) -> bool:
	return OS.get_name() == "Windows" and DisplayServer.get_name() != "headless" \
		and not EngineDebugger.is_active() and tree.get_script() == null \
		and not OS.get_cmdline_user_args().has("--smoke-test") \
		and DRIVERS.has(running())


## [Boot], first thing. True when the game is quitting to relaunch on the
## saved API (build nothing).
static func boot_check(tree: SceneTree) -> bool:
	if _checked:
		return GameConfig.relaunching
	_checked = true
	if not managed(tree):
		return false
	var plan := plan_boot({
		"saved": GameConfig.render_driver,
		"running": running(),
		"default": project_default(),
		"user_args": OS.get_cmdline_user_args(),
		"engine_args": OS.get_cmdline_args(),
		"flag": read_flag(),
		"lobby": _steam_launch_lobby(),
		"path": "" if OS.has_feature("template") else ProjectSettings.globalize_path("res://"),
	})
	if String(plan["saved"]) != GameConfig.render_driver:
		GameConfig.render_driver = String(plan["saved"])
		GameConfig.save_settings()
	if bool(plan["relaunch"]):
		print("[GraphicsApi] %s saved, %s running: relaunching" % [GameConfig.render_driver, running()])
		clear_flag(true)
		GameConfig.relaunching = true
		OS.set_restart_on_exit(true, plan["args"])
		tree.quit()
		return true
	GameConfig.graphics_notice = String(plan["notice"])
	if GameConfig.graphics_notice != "":
		print("[GraphicsApi] ", GameConfig.graphics_notice)
	if String(plan["write_flag"]) != "":
		write_flag(String(plan["write_flag"]))
	return false


## RESTART NOW in Settings: relaunches on the saved API. A live session
## leaves the normal way first (the host saves); a Steam client rejoins the
## same lobby after the restart. [param lost]: see [method restart_args].
static func restart(tree: SceneTree, lost: String = "") -> void:
	var lobby := 0
	if Net.is_online():
		if not Net.is_server() and Net.using_steam():
			lobby = Net.steam_lobby_id
		var screen := LoadingScreen.current
		if screen != null:
			screen.begin()
			screen.set_status("Saving" if Net.is_server() and SaveGame.enabled else "Leaving")
			await tree.process_frame
			await tree.process_frame
		Net.leave("")
	GameConfig.save_settings()
	var args := restart_args(GameConfig.render_driver, OS.get_cmdline_args(), OS.get_cmdline_user_args(),
		"" if OS.has_feature("template") else ProjectSettings.globalize_path("res://"), lobby, lost)
	print("[GraphicsApi] restarting on %s: %s" % [GameConfig.render_driver, " ".join(args)])
	GameConfig.relaunching = true
	OS.set_restart_on_exit(true, args)
	tree.quit()


## [Boot], once: listen for a lost graphics device for the rest of the run
## (managed launches only). One look a second at a flag: no per-frame cost.
static func watch_device_loss(tree: SceneTree) -> void:
	if _loss_watch != null or not managed(tree):
		return
	_loss_watch = LossWatch.new()
	OS.add_logger(_loss_watch)
	var poll := Timer.new()
	poll.name = "GraphicsLossPoll"
	poll.wait_time = LOSS_POLL
	poll.autostart = true
	poll.process_mode = Node.PROCESS_MODE_ALWAYS
	poll.timeout.connect(func() -> void:
		if _loss_watch != null and _loss_watch.lost():
			poll.stop()
			on_device_lost(tree))
	tree.root.add_child.call_deferred(poll)
	if OS.is_debug_build():
		for arg: String in OS.get_cmdline_user_args():
			if arg.begins_with(FAKE_LOSS_ARG):
				var value := arg.trim_prefix(FAKE_LOSS_ARG).trim_prefix("=")
				var after := value.to_float() if value.is_valid_float() else 20.0
				tree.create_timer(after, true, false, true).timeout.connect(func() -> void:
					push_error("Fake device loss (VK_ERROR_DEVICE_LOST), %s" % FAKE_LOSS_ARG))


## The graphics device is gone and nothing will draw again in this process.
## A host saves on the way out ([method restart] / [method NetManager.leave]).
## First loss: restart once on the other API. A loss straight after such a
## restart: a message box (the window itself is dead), then quit.
static func on_device_lost(tree: SceneTree) -> void:
	if _loss_handled:
		return
	_loss_handled = true
	var plan := plan_loss(running(), OS.get_cmdline_user_args())
	print("[GraphicsApi] graphics device lost on %s, restart on %s: %s" % [running(), plan["driver"], plan["restart"]])
	clear_flag()
	if bool(plan["restart"]):
		GameConfig.render_driver = String(plan["driver"])
		restart(tree, String(plan["lost"]))
		return
	if Net.is_online():
		Net.leave("")
	GameConfig.save_settings()
	OS.alert(TranslationServer.translate(LOSS_ALERT), "HOOD")
	tree.quit()


## Steam's launch invite when it came through Steam's API rather than the
## command line (0 = none).
static func _steam_launch_lobby() -> int:
	if not ClassDB.class_exists("Steam") or not Steam.isSteamRunning():
		return 0
	var line := String(Steam.getLaunchCommandLine())
	var at := line.find(INVITE_ARG)
	if at < 0:
		return 0
	for part: String in line.substr(at + INVITE_ARG.length()).replace("=", " ").split(" ", false):
		if part.is_valid_int():
			return part.to_int()
	return 0


static func read_flag() -> String:
	if not FileAccess.file_exists(BOOT_FLAG_PATH):
		return ""
	return FileAccess.get_file_as_string(BOOT_FLAG_PATH).strip_edges()


static func write_flag(driver: String) -> void:
	var file := FileAccess.open(BOOT_FLAG_PATH, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(driver)
	file.close()
	_wrote_flag = true


## The start got far enough (the title menu, a live session, a clean quit).
## Only the process that wrote the note clears it, unless [param any].
static func clear_flag(any: bool = false) -> void:
	if not _wrote_flag and not any:
		return
	_wrote_flag = false
	if FileAccess.file_exists(BOOT_FLAG_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(BOOT_FLAG_PATH))
