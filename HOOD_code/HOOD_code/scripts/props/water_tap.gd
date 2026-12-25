class_name WaterTap
extends Interactable

## E at a water source: the [WaterCooler] and the sink cabinet's tap
## ([member StorageFurniture.water_tap]).
##
## - Holding out a water can that is not full: "Refill Jerrycan", E fills it
##   ([method WaterCan.server_refill_held]); no sip.
## - Otherwise E takes a sip: a small hunger top-up, like any drink. One sip
##   per [member sip_cooldown], decided on the server. The punch and the
##   swallow play once per real sip on every peer ([method _rpc_sip]), never
##   on the presses the cooldown refuses; the prompt reads "Drinking..." with
##   no key until it is ready again, and the tap ticks only meanwhile.
##
## Sounds play at the parent prop. Add it as a child with its own shape.

@export_range(0.0, 100.0, 1.0) var hunger_fill: float = 6.0
## Seconds before the tap gives another sip. Never shorter than the punch.
@export var sip_cooldown: float = 1.2
## Punch [member Interactable.visual_root_path] on a sip or a refill.
@export var punch_on_sip: bool = true
## Toast for the drinker after a sip (plain English, sent to the drinker).
@export var sip_toast: String = "You drink from the cooler."

var _sip_left: float = 0.0


func _ready() -> void:
	super._ready()
	verb = "Drink"
	# The sip plays its own punch and swallow, once per real sip.
	punch_on_interact = false
	sound_on_interact = &""
	prompt_provider = _prompt
	info_provider = func(p: Node) -> bool:
		return is_cooling_down() and not WaterCan.needs_refill(p as Player)
	set_physics_process(false)


func _physics_process(delta: float) -> void:
	_sip_left = maxf(0.0, _sip_left - delta)
	if _sip_left <= 0.0:
		set_physics_process(false)


## True while a sip is still going down (every peer; clients learn it from
## [method _rpc_sip]).
func is_cooling_down() -> bool:
	return _sip_left > 0.0


func _prompt(player: Node) -> String:
	if WaterCan.needs_refill(player as Player):
		return tr("Refill Jerrycan")
	if is_cooling_down():
		return "Drinking..."
	return "Drink from %s" % display_name


func _perform(player: Node) -> void:
	var p := player as Player
	if p == null or not NetUtil.is_server(self):
		return
	if WaterCan.server_refill_held(p):
		_play_refill()
		if multiplayer.multiplayer_peer != null:
			_rpc_refill.rpc()
		return
	if is_cooling_down():
		return
	if p.hunger >= 99.5:
		_tell(p, "You're full.")
		return
	p.feed(hunger_fill)
	_start_sip()
	if multiplayer.multiplayer_peer != null:
		_rpc_sip.rpc()
	_tell(p, sip_toast)


func _start_sip() -> void:
	_sip_left = maxf(sip_cooldown, Interactable.POP_SECONDS)
	set_physics_process(true)
	if punch_on_sip:
		pop()
	Sfx.play_at(Player.EAT_SOUND, _sound_root(), -6.0, randf_range(0.95, 1.05))


## The refill's punch and pour, on every peer.
func _play_refill() -> void:
	if punch_on_sip:
		pop()
	Sfx.play_at(&"fuel_pour", _sound_root(), -8.0, randf_range(1.1, 1.25))


func _sound_root() -> Node3D:
	var host := get_parent() as Node3D
	return host if host != null else self


func _tell(player: Player, text: String) -> void:
	if player.peer_id == NetUtil.SERVER_ID:
		UIManager.toast(text, UIManager.ToastKind.INFO, 1.5)
	else:
		_rpc_toast.rpc_id(player.peer_id, text)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_toast(text: String) -> void:
	if not NetUtil.from_server(self) and multiplayer.multiplayer_peer != null:
		return
	UIManager.toast(text, UIManager.ToastKind.INFO, 1.5)


@rpc("authority", "call_remote", "reliable")
func _rpc_sip() -> void:
	if not NetUtil.from_server(self) and multiplayer.multiplayer_peer != null:
		return
	_start_sip()


@rpc("authority", "call_remote", "reliable")
func _rpc_refill() -> void:
	if not NetUtil.from_server(self) and multiplayer.multiplayer_peer != null:
		return
	_play_refill()
