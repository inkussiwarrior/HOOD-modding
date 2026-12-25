class_name LoadTrace
extends RefCounted

## One log line per loading stage, so a player's log says where a load
## stopped: "[Load] <flow> +<ms since the flow began> ms: <stage> (<detail>)".
## [Boot] names the flows: "title" (the title-screen world at launch and
## after a session), "host" (PLAY as host or solo: session start to the
## player in control) and "join" (the JOIN click to the joined player live).
## A stage that is given up on logs through [method gave_up] with its reason
## (an engine warning, so release builds write it out at once).
##
##   LoadTrace.begin("join")
##   LoadTrace.stage("world built")
##   LoadTrace.gave_up("no body from the host after 60 s")
##   LoadTrace.done()
##
## Smoke `_test_load_stages` reads [member history].

## Longest a flow's stage list is kept ([member history]).
const HISTORY_MAX := 64

## The flow in progress ("" when none) and when it began.
static var flow := ""
static var _began_msec := 0
static var _stage_msec := 0
## The stage a flow is in now ("" before the first).
static var current := ""
## [flow, stage, ms into the flow] of every stage since the process started,
## oldest dropped past [constant HISTORY_MAX]; [flow, "done", ms] ends a flow
## and [flow, "gave up: ...", ms] marks a wait that timed out.
static var history: Array[Array] = []


static func begin(name: String) -> void:
	flow = name
	current = ""
	_began_msec = Time.get_ticks_msec()
	_stage_msec = _began_msec
	_note("begin")
	print("[Load] %s: begin" % name)


## Seconds the flow has been in [member current].
static func stage_seconds() -> float:
	return (Time.get_ticks_msec() - _stage_msec) / 1000.0


static func stage(name: String, detail: String = "") -> void:
	if flow == "":
		return
	current = name
	_stage_msec = Time.get_ticks_msec()
	_note(name)
	print("[Load] %s +%d ms: %s%s" % [flow, _stage_msec - _began_msec, name,
		" (%s)" % detail if detail != "" else ""])


## A wait that was given up: [param why] goes to the log as a warning and the
## flow carries on.
static func gave_up(why: String) -> void:
	var where := flow if flow != "" else "load"
	_note("gave up: %s" % why)
	push_warning("[Load] %s +%d ms: gave up waiting in '%s': %s" % [where,
		Time.get_ticks_msec() - _began_msec, current, why])


static func done() -> void:
	if flow == "":
		return
	_note("done")
	print("[Load] %s +%d ms: done" % [flow, Time.get_ticks_msec() - _began_msec])
	flow = ""
	current = ""


## The stages logged for the latest run of [param name], in order.
static func stages_of(name: String) -> PackedStringArray:
	var out := PackedStringArray()
	for row: Array in history:
		if String(row[0]) != name:
			continue
		if String(row[1]) == "begin":
			out.clear()
		out.append(String(row[1]))
	return out


static func _note(name: String) -> void:
	history.append([flow, name, Time.get_ticks_msec() - _began_msec])
	if history.size() > HISTORY_MAX:
		history.pop_front()
