class_name FoodBuffs
extends Node

## Short boosts from snacks and drinks. Every peer tracks the same timers
## (the server broadcasts each one, [method Player._rpc_buff]): the owning
## client reads [method speed_multiplier] for movement, the server heals
## during REGEN, and the HUD draws a chip per running buff
## ([method active]). Eating the same kind again refreshes the timer and
## keeps the stronger boost.

## Item id -> buffs it gives. Add a row to give any consumable a buff.
const BUFFS := {
	&"energy_drink": [{"kind": &"speed", "power": 0.25, "seconds": 30.0}],
	&"coffee": [{"kind": &"speed", "power": 0.12, "seconds": 45.0}],
	&"soda_cup": [{"kind": &"speed", "power": 0.1, "seconds": 15.0}],
	&"zbrite": [{"kind": &"speed", "power": 0.1, "seconds": 20.0}],
	&"soda_can": [{"kind": &"speed", "power": 0.1, "seconds": 20.0}],
	&"orangus_can": [{"kind": &"speed", "power": 0.1, "seconds": 20.0}],
	&"snack_candy_bar": [{"kind": &"speed", "power": 0.15, "seconds": 20.0}],
	&"snack_cookies": [{"kind": &"regen", "power": 1.5, "seconds": 12.0}],
	&"donut": [{"kind": &"regen", "power": 1.5, "seconds": 10.0}],
	&"donut_chocolate": [{"kind": &"regen", "power": 2.0, "seconds": 10.0}],
	&"water_bottle": [{"kind": &"regen", "power": 1.0, "seconds": 8.0}],
	&"whisky": [{"kind": &"regen", "power": 1.5, "seconds": 12.0}],
	&"champagne": [{"kind": &"speed", "power": 0.15, "seconds": 30.0}],
}
## How each kind reads on the HUD and in item tooltips.
const KINDS := {
	&"speed": {"label": "SPEED", "color": Color(0.36, 0.78, 1.0)},
	&"regen": {"label": "REGEN", "color": Color(0.46, 0.92, 0.5)},
}
## Server: how often REGEN pushes the health it added.
const SYNC_SECONDS := 0.5

var _player: Player
## kind -> {power, left, seconds}
var _active: Dictionary = {}
var _sync_wait := 0.0


func setup(player: Player) -> void:
	_player = player
	set_process(false)


static func of_item(id: StringName) -> Array:
	return BUFFS.get(id, [])


## One line per buff for tooltips: "SPEED +25% 30s".
static func describe(id: StringName) -> PackedStringArray:
	var out := PackedStringArray()
	for row: Dictionary in of_item(id):
		var kind := StringName(row["kind"])
		var label := String((KINDS.get(kind, {}) as Dictionary).get("label", String(kind).to_upper()))
		var power := float(row["power"])
		var amount := "+%d%%" % roundi(power * 100.0) if kind == &"speed" else "+%s HP/s" % String.num(power, 1)
		out.append("%s %s %ds" % [Loc.text(label), amount, roundi(float(row["seconds"]))])
	return out


func apply(id: StringName) -> void:
	for row: Dictionary in of_item(id):
		var kind := StringName(row["kind"])
		var seconds := float(row["seconds"])
		var power := float(row["power"])
		var now: Dictionary = _active.get(kind, {})
		_active[kind] = {
			"power": maxf(power, float(now.get("power", 0.0))),
			"left": maxf(seconds, float(now.get("left", 0.0))),
			"seconds": maxf(seconds, float(now.get("seconds", 0.0))),
		}
	set_process(not _active.is_empty())


func clear() -> void:
	_active.clear()
	set_process(false)


## kind -> {power, left, seconds} of every running buff.
func active() -> Dictionary:
	return _active


func speed_multiplier() -> float:
	return 1.0 + float((_active.get(&"speed", {}) as Dictionary).get("power", 0.0))


func _process(delta: float) -> void:
	for kind: StringName in _active.keys():
		var row: Dictionary = _active[kind]
		row["left"] = float(row["left"]) - delta
		if float(row["left"]) <= 0.0:
			_active.erase(kind)
	_regen(delta)
	if _active.is_empty():
		set_process(false)


func _regen(delta: float) -> void:
	if _player == null or not _active.has(&"regen") or not NetUtil.is_server(_player) or _player.is_dead():
		return
	if _player.health >= _player.max_health:
		return
	var power := float((_active[&"regen"] as Dictionary)["power"])
	_player.health = minf(_player.health + power * delta, _player.max_health)
	_sync_wait -= delta
	if _sync_wait <= 0.0:
		_sync_wait = SYNC_SECONDS
		_player._sync_health()
