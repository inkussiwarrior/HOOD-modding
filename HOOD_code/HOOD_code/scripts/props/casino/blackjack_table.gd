extends StaticBody3D

## Lucky 14 blackjack. Up to [member seat_count] players around the curved
## side (-X); the dealer works the straight edge (+X). The server owns the
## shoe, the seats and the round; every peer draws the same cards on the felt.
##
## A round: seated players bet (DEAL). The deal goes out once everyone seated
## has bet, or [constant BET_WINDOW] seconds after the first bet. Each hand
## then plays in seat order (HIT / PASS / DOUBLE on the first two cards,
## [constant TURN_SECONDS] to act or it passes), the dealer draws to 17 and
## every hand settles: blackjack pays 3:2, a win 1:1, a push returns the bet.
## Results stay up for [constant SETTLE_SECONDS]; betting again starts the next round.
##
## Over the felt only the hand totals float (dealer and each player). The
## buttons and the result line are the seated player's HUD ([BlackjackHud]).

const MODEL := "res://assets/Furniture/CASINO/BlackJackTable.glb"
const HudScript := preload("res://scripts/ui/blackjack_hud.gd")
const CHAIR_MODEL := "res://scenes/props/casino_chair_model.tscn"
## Felt height in the model (metres before [member model_scale]).
const FELT_MODEL_Y := 1.142
## The dealer's black pad by the chip tray: top height and centre (model units).
const PAD_MODEL_Y := 1.152
const PAD_MODEL_X := 0.46
## Table outline in the model: the straight dealer edge at +X, the curved
## player side an ellipse around (DEALER_EDGE, 0) with these half sizes.
const DEALER_EDGE := 0.61
const CURVE := Vector2(1.28, 1.4)
## Seats spread over this arc (degrees either side of -X).
const SEAT_ARC := 50.0
const CHAIR_GAP := 0.46
## The sitter leans in: the seat point sits this far ahead of the chair centre,
## so the camera looks over the cushion onto the felt.
const LEAN_IN := 0.16
const HAND_INSET := 0.24
const DECKS := 4
const RESHUFFLE_AT := 40
const SEAT_RANGE := 5.0
const BETS: Array[int] = [10, 25, 50, 100, 250, 500]
const CARD_SIZE := Vector2(0.1, 0.14)
const CARD_STEP := 0.072
const EYE_HEIGHT := 0.84
## Seated look: tipped down onto the felt.
const SEAT_PITCH := -0.72
const BET_WINDOW := 6.0
const TURN_SECONDS := 25.0
const SETTLE_SECONDS := 5.0
## The total floats just past the far edge of the cards (above them on screen).
const VALUE_LIFT := 0.035

enum Phase { BETTING, PLAYING, SETTLED }
## Per seat.
enum Hand { NONE, BET, PLAYING, STOOD, BUST, BLACKJACK, DONE }

## Table size. 0.76 puts the felt at 0.87 m.
@export var model_scale := 0.76
@export_range(1, 5) var seat_count := 3
## Optional dealer NPC (kept for the scene; results show on the HUD only).
@export var dealer_path: NodePath
@export var min_bet := 10
@export var max_bet := 500

# Server state (also mirrored into the view every peer draws from).
var _phase := Phase.BETTING
var _seats := PackedInt32Array()
var _bets := PackedInt32Array()
## Peer whose cash is on each seat's bet (paid or refunded even when that seat
## was left before the hand ended).
var _bet_peer := PackedInt32Array()
var _status := PackedInt32Array()
var _hands: Array[PackedInt32Array] = []
var _paid := PackedInt32Array()
var _dealer := PackedInt32Array()
var _turn := -1
var _shoe := PackedInt32Array()
var _deal_at := 0
var _turn_until := 0
var _settle_until := 0
var _watch := 0.0

# Every peer.
var _felt_y := 0.8
var _cards: Node3D
var _view: Dictionary = {}
var _hud: Control
## Local wager the HUD shows before DEAL.
var wager := 10

static var _faces: Dictionary = {}
static var _back: Texture2D


func _ready() -> void:
	add_to_group(&"casino_blackjack")
	collision_layer = 1
	collision_mask = 0
	wager = min_bet
	_seats.resize(seat_count)
	_bets.resize(seat_count)
	_bet_peer.resize(seat_count)
	_status.resize(seat_count)
	_paid.resize(seat_count)
	for i in seat_count:
		_hands.append(PackedInt32Array())
	_felt_y = FELT_MODEL_Y * model_scale
	var scene := load(MODEL) as PackedScene
	if scene != null:
		var model := scene.instantiate() as Node3D
		model.name = "Model"
		model.scale = Vector3.ONE * model_scale
		add_child(model)
	var s := model_scale
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var shape := BoxShape3D.new()
	shape.size = Vector3((DEALER_EDGE + CURVE.x) * s, _felt_y, CURVE.y * 2.0 * s)
	col.shape = shape
	col.position = Vector3((DEALER_EDGE - CURVE.x) * s * 0.5, _felt_y * 0.5, 0.0)
	add_child(col)
	_build_seats()
	var interact := Interactable.new()
	interact.name = "Interactable"
	interact.display_name = "Blackjack"
	interact.verb = "Sit"
	interact.max_distance = 3.2
	interact.punch_on_interact = false
	interact.prompt_provider = _prompt
	interact.info_provider = func(who: Node) -> bool: return _free_seat_count() == 0 or (who is Player and (who as Player).hands_full_for_seat())
	var hit := CollisionShape3D.new()
	var hit_shape := BoxShape3D.new()
	hit_shape.size = shape.size + Vector3(0.5, 0.3, 0.2)
	hit.shape = hit_shape
	hit.position = col.position
	interact.add_child(hit)
	add_child(interact)
	interact.interacted.connect(_on_interacted)
	_cards = Node3D.new()
	_cards.name = "FeltCards"
	add_child(_cards)
	tree_exiting.connect(_kick)
	_view = _make_view()
	if not NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		_ask_view.call_deferred()


func _prompt(who: Node) -> String:
	if _free_seat_count() == 0:
		return "Blackjack (table full)"
	if who is Player and (who as Player).hands_full_for_seat():
		return Player.SEAT_HANDS_FULL_TEXT
	return "Sit and play (%s - %s)" % [
		GameState.format_money(min_bet), GameState.format_money(max_bet)]


# --------------------------------------------------------------------------
# Seats
# --------------------------------------------------------------------------

## Felt-edge point and outward normal for seat [param i] (table space).
func _edge(i: int) -> Array:
	var t := 0.0 if seat_count <= 1 else lerpf(-1.0, 1.0, float(i) / float(seat_count - 1))
	var angle := deg_to_rad(SEAT_ARC) * t
	var s := model_scale
	var point := Vector3((DEALER_EDGE - CURVE.x * cos(angle)) * s, 0.0, CURVE.y * sin(angle) * s)
	var normal := Vector3(-cos(angle) / CURVE.x, 0.0, sin(angle) / CURVE.y).normalized()
	return [point, normal]


func _build_seats() -> void:
	var hold := Node3D.new()
	hold.name = "SitPoints"
	add_child(hold)
	var chair_scene := load(CHAIR_MODEL) as PackedScene
	for i in seat_count:
		var edge: Array = _edge(i)
		var point: Vector3 = edge[0]
		var normal: Vector3 = edge[1]
		var at := point + normal * CHAIR_GAP
		# Marker -Z is the way the sitter faces: into the table.
		var facing := Basis.looking_at(-normal, Vector3.UP)
		var sit := Marker3D.new()
		sit.name = "Sit_%d" % i
		sit.transform = Transform3D(facing, at - normal * LEAN_IN + Vector3.UP * 0.48)
		hold.add_child(sit)
		var stand := Marker3D.new()
		stand.name = "Stand_%d" % i
		stand.position = at + normal * 0.7
		hold.add_child(stand)
		if chair_scene != null:
			var chair := chair_scene.instantiate() as Node3D
			chair.name = "Chair_%d" % i
			chair.transform = Transform3D(facing, at)
			add_child(chair)


func sit_transform(slot: int = 0) -> Transform3D:
	var sit := get_node_or_null(NodePath("SitPoints/Sit_%d" % slot)) as Marker3D
	return sit.global_transform if sit != null else global_transform


func stand_position(slot: int = 0) -> Vector3:
	var stand := get_node_or_null(NodePath("SitPoints/Stand_%d" % slot)) as Marker3D
	return stand.global_position if stand != null else global_position - global_basis.x * 1.4


## Where seat [param i]'s cards sit on the felt, and the way its player reads them.
func _hand_spot(i: int) -> Array:
	var edge: Array = _edge(i)
	var normal: Vector3 = edge[1]
	return [(edge[0] as Vector3) - normal * HAND_INSET, -normal]


func seat_of(peer: int) -> int:
	return _seats.find(peer) if peer != 0 else -1


func _free_seat_count() -> int:
	var n := 0
	for peer in _seats:
		if peer == 0:
			n += 1
	return n


func seat_pitch() -> float:
	return SEAT_PITCH


func release_sitter(peer: int) -> void:
	var i := seat_of(peer)
	if i >= 0:
		_free_seat(i)


func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null or p.is_sitting():
		return
	if NetUtil.is_server(self):
		request_sit()
	else:
		request_sit.rpc_id(1)


# --------------------------------------------------------------------------
# Client actions (the HUD buttons)
# --------------------------------------------------------------------------

func client_deal() -> void:
	_send(&"request_bet", [wager])


func client_hit() -> void:
	_send(&"request_hit", [])


func client_stand() -> void:
	_send(&"request_stand", [])


func client_double() -> void:
	_send(&"request_double", [])


func client_leave() -> void:
	_close_hud()
	_send(&"request_leave", [])


## Space: the main button (deal, or hit on your turn).
func client_play() -> void:
	if my_turn():
		client_hit()
	elif can_bet():
		client_deal()


func client_bet_step(dir: int) -> void:
	if not can_bet():
		return
	var bets := allowed_bets()
	var i := bets.find(wager)
	if i < 0:
		i = 0
	wager = bets[clampi(i + dir, 0, bets.size() - 1)]
	Sfx.play_ui(&"ui_click", -14.0)
	if _hud != null:
		_hud.call(&"refresh")


func allowed_bets() -> Array[int]:
	var out: Array[int] = []
	for b in BETS:
		if b >= min_bet and b <= max_bet:
			out.append(b)
	if out.is_empty():
		out.append(min_bet)
	return out


func _send(method: StringName, args: Array) -> void:
	if NetUtil.is_server(self):
		callv(method, args)
	else:
		var call_args: Array = [1, method]
		call_args.append_array(args)
		callv(&"rpc_id", call_args)


# --------------------------------------------------------------------------
# Local view queries (HUD)
# --------------------------------------------------------------------------

func view() -> Dictionary:
	return _view


func local_seat() -> int:
	var seats: PackedInt32Array = _view.get("seats", PackedInt32Array())
	return seats.find(_local_peer())


func my_turn() -> bool:
	var i := local_seat()
	return i >= 0 and int(_view.get("phase", 0)) == Phase.PLAYING and int(_view.get("turn", -1)) == i


func can_double() -> bool:
	var hands: Array = _view.get("hands", [])
	var i := local_seat()
	return my_turn() and i < hands.size() and (hands[i] as PackedInt32Array).size() == 2


## Betting is open to you: the table is between rounds and you have not bet yet.
func can_bet() -> bool:
	var i := local_seat()
	if i < 0:
		return false
	var phase := int(_view.get("phase", 0))
	var status: PackedInt32Array = _view.get("status", PackedInt32Array())
	if phase == Phase.SETTLED:
		return true
	return phase == Phase.BETTING and i < status.size() and status[i] == Hand.NONE


func _local_peer() -> int:
	var p := UIManager.local_player as Player
	return p.peer_id if p != null else 1


# --------------------------------------------------------------------------
# Server
# --------------------------------------------------------------------------

func _sender() -> int:
	var id := multiplayer.get_remote_sender_id()
	return 1 if id == 0 else id


func _near(p: Player) -> bool:
	return p != null and p.global_position.distance_to(global_position) <= SEAT_RANGE


@rpc("any_peer", "call_remote", "reliable")
func request_sit() -> void:
	if not NetUtil.is_server(self):
		return
	var peer := _sender()
	var p := NetUtil.player_for_peer(peer)
	if not _near(p):
		return
	if p.hands_full_for_seat() and seat_of(peer) < 0:
		_tell(peer, Player.SEAT_HANDS_FULL_TEXT)
		return
	var slot := seat_of(peer)
	if slot < 0:
		var best := INF
		for i in seat_count:
			var taken := _seats[i]
			if taken != 0 and _near(NetUtil.player_for_peer(taken)):
				continue
			var d := p.global_position.distance_to(sit_transform(i).origin)
			if d < best:
				best = d
				slot = i
	if slot < 0:
		_tell(peer, "This table is full.")
		return
	if _seats[slot] != peer:
		_clear_seat(slot)
		_seats[slot] = peer
	set_physics_process(true)
	if p.peer_id == 1 or multiplayer.multiplayer_peer == null:
		_rpc_seat(slot)
	else:
		_rpc_seat.rpc_id(p.peer_id, slot)
	_push()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_seat(slot: int) -> void:
	if not NetUtil.from_server(self):
		return
	var p := UIManager.local_player as Player
	if p == null or p.is_sitting():
		return
	p.begin_sit(self, sit_transform(slot), stand_position(slot), EYE_HEIGHT)
	_open_hud()


@rpc("any_peer", "call_remote", "reliable")
func request_bet(bet: int) -> void:
	if not NetUtil.is_server(self):
		return
	var peer := _sender()
	var i := seat_of(peer)
	var p := NetUtil.player_for_peer(peer)
	if i < 0 or not _near(p):
		return
	if _phase == Phase.SETTLED:
		_new_round()
	if _phase != Phase.BETTING or _status[i] != Hand.NONE:
		return
	bet = clampi(bet, min_bet, max_bet)
	if not GameState.try_spend(bet, p):
		_tell(peer, "Need %s in cash." % GameState.format_money(bet))
		return
	_bets[i] = bet
	_bet_peer[i] = peer
	_status[i] = Hand.BET
	Sfx.play_at(&"ui_click", self, -10.0, 1.2)
	var waiting := false
	for j in seat_count:
		if _seats[j] != 0 and _status[j] == Hand.NONE:
			waiting = true
	if waiting:
		if _deal_at == 0:
			_deal_at = Time.get_ticks_msec() + int(BET_WINDOW * 1000.0)
		_push()
	else:
		_deal()


@rpc("any_peer", "call_remote", "reliable")
func request_hit() -> void:
	if not NetUtil.is_server(self):
		return
	var i := seat_of(_sender())
	if i < 0 or _phase != Phase.PLAYING or _turn != i:
		return
	_hands[i].append(_draw())
	_fx_cards()
	var value := hand_value(_hands[i])
	if value > 21:
		_status[i] = Hand.BUST
		_next_turn()
	elif value == 21:
		_status[i] = Hand.STOOD
		_next_turn()
	else:
		_turn_until = Time.get_ticks_msec() + int(TURN_SECONDS * 1000.0)
		_push()


@rpc("any_peer", "call_remote", "reliable")
func request_stand() -> void:
	if not NetUtil.is_server(self):
		return
	var i := seat_of(_sender())
	if i < 0 or _phase != Phase.PLAYING or _turn != i:
		return
	_status[i] = Hand.STOOD
	_next_turn()


@rpc("any_peer", "call_remote", "reliable")
func request_double() -> void:
	if not NetUtil.is_server(self):
		return
	var peer := _sender()
	var i := seat_of(peer)
	var p := NetUtil.player_for_peer(peer)
	if i < 0 or p == null or _phase != Phase.PLAYING or _turn != i or _hands[i].size() != 2:
		return
	if not GameState.try_spend(_bets[i], p):
		_tell(peer, "Need %s more to double." % GameState.format_money(_bets[i]))
		return
	_bets[i] *= 2
	_hands[i].append(_draw())
	_fx_cards()
	_status[i] = Hand.BUST if hand_value(_hands[i]) > 21 else Hand.STOOD
	_next_turn()


@rpc("any_peer", "call_remote", "reliable")
func request_leave() -> void:
	if not NetUtil.is_server(self):
		return
	var i := seat_of(_sender())
	if i >= 0:
		_free_seat(i)


## Server: seat [param i] empties. A bet already down plays out as a pass.
func _free_seat(i: int) -> void:
	var peer := _seats[i]
	if _phase == Phase.PLAYING and _status[i] == Hand.PLAYING:
		_status[i] = Hand.STOOD
		if _turn == i:
			_next_turn()
	_seats[i] = 0
	if _phase != Phase.PLAYING:
		_clear_seat(i)
	_push()
	if peer != 0:
		if peer == 1 or multiplayer.multiplayer_peer == null:
			_rpc_stand()
		else:
			_rpc_stand.rpc_id(peer)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_stand() -> void:
	if not NetUtil.from_server(self):
		return
	var p := UIManager.local_player as Player
	if p != null and p.is_sitting() and p.current_seat() == self:
		p.force_stand()
	_close_hud()


func _clear_seat(i: int) -> void:
	# A stake down before the deal goes back to whoever put it there (they
	# stood up, walked off or were knocked off the stool in the bet window).
	if _phase == Phase.BETTING and _status[i] == Hand.BET and _bets[i] > 0:
		var p := NetUtil.player_for_peer(_bet_peer[i])
		if p != null:
			GameState.add_money(_bets[i], p, false)
	_bets[i] = 0
	_bet_peer[i] = 0
	_status[i] = Hand.NONE
	_hands[i] = PackedInt32Array()
	_paid[i] = 0


func _new_round() -> void:
	_phase = Phase.BETTING
	_dealer = PackedInt32Array()
	_turn = -1
	_deal_at = 0
	_settle_until = 0
	for i in seat_count:
		_clear_seat(i)


func _deal() -> void:
	_deal_at = 0
	var any := false
	for i in seat_count:
		if _status[i] == Hand.BET and _seats[i] != 0:
			any = true
		elif _status[i] == Hand.BET:
			_clear_seat(i)
	if not any:
		_new_round()
		_push()
		return
	if _shoe.size() < RESHUFFLE_AT:
		_shuffle()
	for _round in 2:
		for i in seat_count:
			if _status[i] == Hand.BET:
				_hands[i].append(_draw())
		_dealer.append(_draw())
	for i in seat_count:
		if _status[i] == Hand.BET:
			_status[i] = Hand.BLACKJACK if hand_value(_hands[i]) == 21 else Hand.PLAYING
	_phase = Phase.PLAYING
	_fx_cards()
	if hand_value(_dealer) == 21:
		_settle()
		return
	_turn = -1
	_next_turn()


## Server: hand the turn to the next seat still playing, or play the dealer.
func _next_turn() -> void:
	for i in range(_turn + 1, seat_count):
		if _status[i] == Hand.PLAYING:
			_turn = i
			_turn_until = Time.get_ticks_msec() + int(TURN_SECONDS * 1000.0)
			_push()
			return
	_turn = -1
	_settle()


func _settle() -> void:
	var live := false
	for i in seat_count:
		if _status[i] in [Hand.STOOD, Hand.PLAYING]:
			live = true
	if live and hand_value(_dealer) != 21:
		while hand_value(_dealer) < 17:
			_dealer.append(_draw())
	var theirs := hand_value(_dealer)
	var dealer_bj := theirs == 21 and _dealer.size() == 2
	for i in seat_count:
		if _status[i] in [Hand.NONE, Hand.BET]:
			continue
		var mine := hand_value(_hands[i])
		var bet := _bets[i]
		var pay := 0
		if _status[i] == Hand.BLACKJACK:
			@warning_ignore("integer_division")
			pay = bet if dealer_bj else bet + bet * 3 / 2
		elif _status[i] == Hand.BUST or dealer_bj:
			pay = 0
		elif theirs > 21 or mine > theirs:
			pay = bet * 2
		elif mine == theirs:
			pay = bet
		_paid[i] = pay
		_status[i] = Hand.DONE if _status[i] != Hand.BLACKJACK else Hand.BLACKJACK
		# The player who bet, seated or not: a hand left mid-round still pays.
		var p := NetUtil.player_for_peer(_bet_peer[i])
		if pay > 0 and p != null:
			# Only the winnings count as earned; the stake was the player's.
			GameState.add_money(pay, p, false)
			GameState.note_earned(pay - bet)
	_phase = Phase.SETTLED
	_settle_until = Time.get_ticks_msec() + int(SETTLE_SECONDS * 1000.0)
	_push()


func _shuffle() -> void:
	_shoe = PackedInt32Array()
	for d in DECKS:
		for c in 52:
			_shoe.append(c)
	for i in range(_shoe.size() - 1, 0, -1):
		var j := randi() % (i + 1)
		var tmp := _shoe[i]
		_shoe[i] = _shoe[j]
		_shoe[j] = tmp


func _draw() -> int:
	if _shoe.is_empty():
		_shuffle()
	var card := _shoe[_shoe.size() - 1]
	_shoe.resize(_shoe.size() - 1)
	return card


## Best total for a hand of cards 0..51 (rank = card % 13, 0 = ace).
static func hand_value(cards: PackedInt32Array) -> int:
	var total := 0
	var aces := 0
	for c in cards:
		var rank := c % 13
		if rank == 0:
			aces += 1
			total += 11
		elif rank >= 9:
			total += 10
		else:
			total += rank + 1
	while total > 21 and aces > 0:
		total -= 10
		aces -= 1
	return total


func _physics_process(delta: float) -> void:
	if not NetUtil.is_server(self):
		set_physics_process(false)
		return
	var now := Time.get_ticks_msec()
	if _phase == Phase.BETTING and _deal_at != 0 and now >= _deal_at:
		_deal()
	elif _phase == Phase.PLAYING and _turn >= 0 and now >= _turn_until:
		_status[_turn] = Hand.STOOD
		_next_turn()
	elif _phase == Phase.SETTLED and now >= _settle_until:
		_new_round()
		_push()
	_watch -= delta
	if _watch > 0.0:
		return
	_watch = 1.0
	var anyone := false
	for i in seat_count:
		if _seats[i] != 0 and not _near(NetUtil.player_for_peer(_seats[i])):
			_free_seat(i)
		anyone = anyone or _seats[i] != 0
	# An empty table between rounds sleeps; request_sit wakes it.
	if not anyone and _phase == Phase.BETTING and _deal_at == 0:
		set_physics_process(false)


func _kick() -> void:
	_close_hud()
	if NetUtil.is_server(self):
		for i in seat_count:
			if _seats[i] != 0:
				_free_seat(i)


# --------------------------------------------------------------------------
# Replication
# --------------------------------------------------------------------------

func _make_view() -> Dictionary:
	var dealer := _dealer.duplicate()
	if _phase == Phase.PLAYING and dealer.size() > 1:
		dealer[1] = -1
	var shown := PackedInt32Array()
	for c in dealer:
		if c >= 0:
			shown.append(c)
	var values := PackedInt32Array()
	for hand in _hands:
		values.append(hand_value(hand))
	var turn_left := 0.0
	if _turn >= 0:
		turn_left = maxf(0.0, float(_turn_until - Time.get_ticks_msec()) / 1000.0)
	return {
		"phase": int(_phase),
		"seats": _seats.duplicate(),
		"bets": _bets.duplicate(),
		"status": _status.duplicate(),
		"hands": _hands.duplicate(true),
		"values": values,
		"paid": _paid.duplicate(),
		"dealer": dealer,
		"dealer_value": hand_value(shown),
		"turn": _turn,
		"turn_left": turn_left,
		"deal_in": maxf(0.0, float(_deal_at - Time.get_ticks_msec()) / 1000.0) if _deal_at != 0 else 0.0,
	}


func _push() -> void:
	var v := _make_view()
	if multiplayer.multiplayer_peer == null:
		_rpc_view(v)
	else:
		_rpc_view.rpc(v)


func _ask_view() -> void:
	if is_inside_tree() and multiplayer.multiplayer_peer != null:
		_rpc_view_please.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_view_please() -> void:
	if NetUtil.is_server(self):
		_rpc_view.rpc_id(multiplayer.get_remote_sender_id(), _make_view())


@rpc("any_peer", "call_local", "reliable")
func _rpc_view(v: Dictionary) -> void:
	if not NetUtil.from_server(self):
		return
	_view = v
	_draw_felt()
	if _hud != null:
		_hud.call(&"refresh")


func _tell(peer: int, text: String) -> void:
	if peer == 1 or multiplayer.multiplayer_peer == null:
		UIManager.toast(text, UIManager.ToastKind.WARN)
	else:
		_rpc_tell.rpc_id(peer, text)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_tell(text: String) -> void:
	if NetUtil.from_server(self):
		UIManager.toast(text, UIManager.ToastKind.WARN)


func _fx_cards() -> void:
	if multiplayer.multiplayer_peer == null:
		_rpc_card_fx()
	else:
		_rpc_card_fx.rpc()


@rpc("any_peer", "call_local", "unreliable")
func _rpc_card_fx() -> void:
	if NetUtil.from_server(self):
		Sfx.play_at(&"card_deal", self, -8.0, randf_range(0.9, 1.1))


# --------------------------------------------------------------------------
# HUD
# --------------------------------------------------------------------------

func _open_hud() -> void:
	_close_hud()
	var hud := UIManager.hud_node()
	if hud == null:
		return
	_hud = HudScript.new()
	_hud.name = "BlackjackHud"
	_hud.set(&"table", self)
	hud.add_child(_hud)


func _close_hud() -> void:
	if _hud != null and is_instance_valid(_hud):
		_hud.queue_free()
	_hud = null


# --------------------------------------------------------------------------
# Felt (every peer)
# --------------------------------------------------------------------------

func _draw_felt() -> void:
	if _cards == null:
		return
	for child: Node in _cards.get_children():
		_cards.remove_child(child)
		child.queue_free()
	if DisplayServer.get_name() == "headless":
		return
	var phase := int(_view.get("phase", 0))
	var dealer: PackedInt32Array = _view.get("dealer", PackedInt32Array())
	# The dealer's row lies on the black pad by the tray, read from the middle seat.
	var dealer_at := Vector3(PAD_MODEL_X, PAD_MODEL_Y - FELT_MODEL_Y, 0.0) * model_scale
	_lay_hand(dealer, dealer_at, Vector3(1, 0, 0), int(_view.get("dealer_value", 0)), Color.WHITE)
	var hands: Array = _view.get("hands", [])
	var values: PackedInt32Array = _view.get("values", PackedInt32Array())
	var status: PackedInt32Array = _view.get("status", PackedInt32Array())
	var paid: PackedInt32Array = _view.get("paid", PackedInt32Array())
	var turn := int(_view.get("turn", -1))
	for i in mini(hands.size(), seat_count):
		var hand := hands[i] as PackedInt32Array
		if hand.is_empty():
			continue
		var spot: Array = _hand_spot(i)
		var tint := Color.WHITE
		var v := values[i] if i < values.size() else 0
		if v > 21:
			tint = Color(1.0, 0.42, 0.38)
		elif phase == Phase.SETTLED and i < paid.size():
			tint = Color(0.5, 1.0, 0.55) if paid[i] > 0 else Color(0.75, 0.75, 0.75)
		elif i < status.size() and status[i] == Hand.BLACKJACK or v == 21:
			tint = Color(1.0, 0.85, 0.35)
		elif i == turn:
			tint = Color(1.0, 0.95, 0.6)
		_lay_hand(hand, spot[0], spot[1], v, tint)


## Lays [param cards] fanned left to right for a reader looking along
## [param away] (from the reader into the table), with the total above.
func _lay_hand(cards: PackedInt32Array, center: Vector3, away: Vector3, value: int,
		tint: Color) -> void:
	var n := cards.size()
	if n == 0:
		return
	var basis := Basis.looking_at(away, Vector3.UP)
	var right := basis.x
	for i in n:
		var offset := (float(i) - float(n - 1) * 0.5) * CARD_STEP
		var card := _make_card(cards[i])
		card.transform = Transform3D(basis,
			center + right * offset + Vector3.UP * (_felt_y + 0.002 + 0.0007 * float(i)))
		_cards.add_child(card)
	var label := Label3D.new()
	label.name = "Total"
	label.text = str(value)
	UITheme.apply_label3d(label, true)
	label.font_size = 64
	label.outline_size = 14
	label.pixel_size = 0.0013
	label.modulate = tint
	label.outline_modulate = Color(0.0, 0.0, 0.0, 0.9)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.position = center + away.normalized() * (CARD_SIZE.y * 0.5 + 0.02) \
		+ Vector3.UP * (_felt_y + VALUE_LIFT)
	_cards.add_child(label)


## One card lying on the felt: local -Z is the top edge (away from the reader).
func _make_card(card: int) -> Node3D:
	var root := Node3D.new()
	var face := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = CARD_SIZE
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mat.albedo_texture = _back_tex() if card < 0 else _face_tex(suit_of(card))
	quad.material = mat
	face.mesh = quad
	face.rotation.x = -PI * 0.5
	face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(face)
	if card < 0:
		return root
	var ranks: Array[String] = ["A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K"]
	var red := suit_of(card) == 1 or suit_of(card) == 2
	for corner in 2:
		var rank := Label3D.new()
		rank.text = ranks[card % 13]
		UITheme.apply_label3d(rank, true)
		rank.font_size = 110
		rank.outline_size = 0
		rank.pixel_size = 0.00036
		rank.modulate = Color(0.78, 0.06, 0.08) if red else Color(0.06, 0.06, 0.08)
		rank.alpha_cut = Label3D.ALPHA_CUT_DISCARD
		rank.shaded = false
		rank.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var x := -CARD_SIZE.x * 0.5 + 0.016
		var z := -CARD_SIZE.y * 0.5 + 0.019
		if corner == 0:
			rank.transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(x, 0.0008, z))
		else:
			rank.transform = Transform3D(Basis(Vector3.UP, PI) * Basis(Vector3.RIGHT, -PI * 0.5),
				Vector3(-x, 0.0008, -z))
		root.add_child(rank)
	return root


## Face for suit [param suit] ([method suit_of]): white card, rounded edge, a
## big pip in the middle and a small one under each corner rank. The rank
## itself is a label in the game font.
static func _face_tex(suit: int) -> Texture2D:
	if _faces.has(suit):
		return _faces[suit]
	var w := 170
	var h := 240
	var img := _card_blank(w, h, Color(0.97, 0.96, 0.93), Color(0.55, 0.55, 0.55))
	var red := suit == 1 or suit == 2
	var ink := Color(0.78, 0.06, 0.08) if red else Color(0.06, 0.06, 0.08)
	_pip(img, suit, w >> 1, (h >> 1) + 10, 46, ink)
	_pip(img, suit, 28, 80, 13, ink)
	_pip(img, suit, w - 28, h - 80, 13, ink)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_faces[suit] = tex
	return tex


static func _back_tex() -> Texture2D:
	if _back != null:
		return _back
	var w := 170
	var h := 240
	var img := _card_blank(w, h, Color(0.55, 0.06, 0.1), Color(0.95, 0.88, 0.7))
	for y in range(14, h - 14):
		for x in range(14, w - 14):
			if (x + y) % 18 < 3 or (x - y + 400) % 18 < 3:
				img.set_pixel(x, y, Color(0.85, 0.66, 0.36))
	img.generate_mipmaps()
	_back = ImageTexture.create_from_image(img)
	return _back


static func _card_blank(w: int, h: int, fill: Color, edge: Color) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var r := 14.0
	for y in h:
		for x in w:
			var cx := clampf(x, r, w - 1 - r)
			var cy := clampf(y, r, h - 1 - r)
			var d := Vector2(x - cx, y - cy).length()
			if d <= r:
				img.set_pixel(x, y, edge if d > r - 3.0 else fill)
	return img


static func _pip(img: Image, suit: int, cx: int, cy: int, s: int, ink: Color) -> void:
	for y in range(-s - 2, s + 3):
		for x in range(-s - 2, s + 3):
			if _in_suit(suit, float(x) / float(s), float(y) / float(s)):
				var px := cx + x
				var py := cy + y
				if px >= 0 and py >= 0 and px < img.get_width() and py < img.get_height():
					img.set_pixel(px, py, ink)


## Unit-space suit shapes (x, y in -1..1, y down).
static func _in_suit(suit: int, x: float, y: float) -> bool:
	match suit:
		0:
			# Spade: an upside-down heart on a flared stem.
			var stem := absf(x) <= 0.1 + maxf(0.0, y - 0.55) * 0.9 and y >= 0.2 and y <= 1.0
			return stem or _heart(x, -y + 0.1)
		1:
			return _heart(x, y)
		2:
			return absf(x) * 1.3 + absf(y) <= 1.0
		_:
			var leaves := Vector2(x, y + 0.48).length() <= 0.42 \
				or Vector2(x + 0.46, y + 0.08).length() <= 0.42 \
				or Vector2(x - 0.46, y + 0.08).length() <= 0.42
			var stem := absf(x) <= 0.1 + maxf(0.0, y - 0.55) * 0.9 and y >= 0.0 and y <= 1.0
			return leaves or stem


static func _heart(x: float, y: float) -> bool:
	var lobes := Vector2(x + 0.46, y + 0.3).length() <= 0.52 \
		or Vector2(x - 0.46, y + 0.3).length() <= 0.52
	return lobes or (y >= -0.3 and y <= 0.95 and absf(x) <= (0.95 - y) * 0.78)


## 0 spades, 1 hearts, 2 diamonds, 3 clubs (cards 0..51, 13 per suit).
static func suit_of(card: int) -> int:
	return clampi(int(float(card) / 13.0), 0, 3)
