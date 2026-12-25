class_name HomelessNpc
extends Npc

## Stationary sit / slouch. Blends [member loop_anim] over the shared
## locomotion graph as a full-body pose, so panic / flee blends back out
## to walk or jog instead of cutting.

@export var loop_anim: StringName = &"homeless"

## Talk replies that hand him cash: option id -> dollars
## ([method server_give_money]). Each shows only while the talker's bag holds
## that much cash.
const GIFTS := {&"give_5": 5, &"give_20": 20}
## A gift at or over this takes a [code]thanks_big[/code] line
## ([DialogueBank] `homeless`), under it a [code]thanks_small[/code] one.
const BIG_GIFT := 20


func uses_talk_anim() -> bool:
	return false


## Seen it all, tells nobody: no suspicion eye and no 911 call when a player
## picks a lock (or pulls a gun) next to them.
func reports_crime() -> bool:
	return false


func suspicion_ratio() -> float:
	return 0.0


func _ready() -> void:
	pinned = true
	wander_radius = 0.0
	if archetype == &"wanderer":
		archetype = &"homeless"
	super._ready()
	if character != null:
		character.play_body_loop(loop_anim)


func _update_visual() -> void:
	_apply_cull()
	if is_dead() or _ragdolling:
		_hide_head_meters()
	if character == null or (visual != null and not visual.visible):
		return
	if character.is_talking():
		character.stop_talk()
	_sync_call_meter()
	if net_state == STATE_PANIC:
		character.set_locomotion(FLEE_SPEED)
		return
	if net_state == 1:
		character.set_locomotion(walk_speed)
		return
	if net_state == STATE_BRAWL:
		# Up off the spot and swinging: stand, fists up (the slouch loop
		# would hide the punches).
		character.set_locomotion(0.0)
		character.raise_fist_guard()
		return
	character.play_body_loop(loop_anim)


## "Here, have $5": the give-money reply's label.
static func gift_label(amount: int) -> String:
	return "Here, have %s" % GameState.format_money(amount)


## The give-money replies the talker can afford go first. A scripted talk
## (one with a quest continue) is left as it is.
func _present_to(peer: int, text: String, options: Array) -> void:
	super._present_to(peer, text, _with_gifts(NetUtil.player_for_peer(peer), options))


func _with_gifts(player: Player, options: Array) -> Array:
	if player == null or is_dead():
		return options
	for row: Variant in options:
		if typeof(row) == TYPE_DICTIONARY \
				and StringName((row as Dictionary).get("id", &"")) == QuestLog.CONTINUE:
			return options
	var cash := GameState.cash_count(player)
	var out: Array = []
	for id: StringName in GIFTS:
		var amount := int(GIFTS[id])
		if cash >= amount:
			out.append({"id": id, "label": gift_label(amount)})
	out.append_array(options)
	return out


func _handle_option(option_id: StringName, peer: int) -> void:
	if not GIFTS.has(option_id):
		super._handle_option(option_id, peer)
		return
	var player := NetUtil.player_for_peer(peer)
	if player == null:
		return
	var text := server_give_money(player, int(GIFTS[option_id]))
	_present_to(peer, text, QuestLog.merged_options(archetype))


## Server: [param player] hands this man [param amount] cash out of their bag
## ([method GameState.try_spend], the cash a purchase takes). Returns his
## line: thanks, or a dig when the bag is short (nothing is taken then).
func server_give_money(player: Player, amount: int) -> String:
	if not NetUtil.is_server(self) or player == null or is_dead() or amount <= 0:
		return "..."
	if not GameState.try_spend(amount, player):
		return DialogueBank.random_line(archetype, "broke")
	_purchase_fx.rpc(player.peer_id)
	return DialogueBank.random_line(archetype, "thanks_big" if amount >= BIG_GIFT else "thanks_small")
