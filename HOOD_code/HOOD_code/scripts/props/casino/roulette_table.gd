class_name RouletteTable
extends StaticBody3D

## Lucky 14 roulette: the RouletteTable.glb felt and the CasinoRoulette.glb
## wheel, playable by everyone seated at the table's chairs.
##
## E sits you in the nearest free chair; your view rises over the table
## ([RouletteHud]) and you click chips onto the felt: straight numbers and 0,
## red / black, even / odd, 1-18 / 19-36, the dozens and the columns. The felt
## also prints a 00, but the wheel is single-zero, so that box takes no bets.
## Each seat gets its own chip colour for as long as it is held. The stake is
## only taken when the ball is launched, so leaving (or dropping) before the
## spin costs nothing. The spin starts once everyone seated is READY, or
## [constant BET_WINDOW] seconds after the first READY.
##
## The server owns the seats, the chips and the spin. The ball is a real sim
## ([RouletteSim]) stepped on the server; where it comes to rest decides the
## number. Clients get the spin's start values (the rotor coasts in closed
## form) and the ball's position 20 times a second, and play both back a
## moment behind, interpolated round the wheel, so every peer sees the same
## landing. Winners are paid at once; the result shows on each peer when its
## ball lands there: losing chips are swept, each winning bet floats its win
## in the owner's chip colour with the slot machines' confetti.

const HudScript := preload("res://scripts/ui/roulette_hud.gd")
const SlotMachine := preload("res://scripts/props/casino/slot_machine.gd")
const CHIP_MODEL := "res://assets/Furniture/CASINO/RedToken.glb"
const CHAIR_MODEL := "res://scenes/props/casino_chair_model.tscn"
const GROUP := &"casino_roulette"

enum Phase { BETTING, SPINNING, RESULT }

## Felt height in the model, and the felt texture's layout (Atlas 2 pixels).
## Model z runs against the texture's u, model x with its v.
const FELT_Y := 1.1012
const U0 := 805.699
const U_PER_M := 121.877
const V0 := 469.893
const V_PER_M := 135.05
## Number grid column lines (u), then the 2 to 1 column's far edge, the zero box.
const GRID_U: Array[int] = [694, 727, 761, 794, 828, 861, 895, 928, 962, 995, 1029, 1062, 1096]
const COLUMN_U := 1129
const ZERO_U := 668
## Row lines (v): the three number rows, the dozens row, the outside row; the
## zero box splits into 00 (top) and 0 at ZERO_SPLIT_V.
const ROWS_V: Array[int] = [397, 439, 480, 522]
const DOZEN_V := 547
const OUTSIDE_V := 572
const ZERO_SPLIT_V := 460

## Bet ids: 0-36 are straight numbers; the rest are outside bets.
const RED := 40
const BLACK := 41
const EVEN := 42
const ODD := 43
const LOW := 44
const HIGH := 45
const DOZEN_1 := 46
const COLUMN_1 := 49

const CHIP_VALUES: Array[int] = [10, 25, 50, 100, 250, 500]
## Most a seat can stake on one bet, and chips a seat can have down.
const ZONE_LIMIT := 2000
const SEAT_CHIP_LIMIT := 60
## Chips are the CASINO token, scaled to the oversized felt.
const CHIP_SCALE := 2.0
## Chips are drawn a little thicker than the token so a stack reads from above.
const CHIP_THICK := 2.7
const CHIP_STACK_SHOWN := 30
## Seat chip colours (one per seat while seated, picked at random).
const COLORS: Array[Color] = [
	Color(0.88, 0.14, 0.14), Color(0.18, 0.42, 0.95), Color(0.97, 0.76, 0.16),
	Color(0.62, 0.28, 0.9), Color(1.0, 0.5, 0.12), Color(0.12, 0.78, 0.72),
	Color(0.98, 0.45, 0.72),
]

## Seated betting view, table space (see [method betting_view]): high over
## the +X side, the pendant lamp hidden for the seated player.
const BET_VIEW_EYE := Vector3(1.55, 3.65, 0.3)
const BET_VIEW_AT := Vector3(0.1, FELT_Y, 0.3)
const BET_VIEW_HALF_WIDTH := 3.25
## The pendant over the felt: a Casino_Lamp within this flat distance of the
## felt's middle, between these heights over it.
const LAMP_MODEL := "Casino_Lamp.glb"
const LAMP_REACH := 1.6
const LAMP_RISE := Vector2(0.6, 4.0)
const SEAT_RANGE := 5.0
const EYE_HEIGHT := 0.92
const BET_WINDOW := 15.0
## The result stays on the felt this long after the ball lands.
const RESULT_HOLD := 6.0
## Clients play the ball this far behind the newest snapshot.
const PLAYBACK_DELAY := 0.15
const SNAPSHOT_TICKS := 3
## The wins pop this long after the ball lands (a seated player's view is
## back on the felt by then); losing chips are swept from SWEEP_DELAY over
## SWEEP_SECONDS.
const POP_DELAY := 1.6
const SWEEP_DELAY := 1.75
const SWEEP_SECONDS := 0.55
const DROP_SECONDS := 0.14

## Optional: the chairs players sit in (casino chairs placed round the table).
## Empty: the table builds three of its own along its +X side.
@export var chair_paths: Array[NodePath] = []
@export var min_chip := 10

# Server state.
var _phase := Phase.BETTING
var _seats := PackedInt32Array()
var _colors := PackedInt32Array()
var _ready_flags := PackedInt32Array()
## Per seat: bet id -> PackedInt32Array of chip values, in the order laid.
var _bets: Array[Dictionary] = []
## The peer whose chips ride on a seat during a spin (a leaver's bets play on).
var _bet_peer := PackedInt32Array()
var _staked := PackedInt32Array()
var _paid := PackedInt32Array()
var _result := -1
var _spin_id := 0
var _spin_at := 0
var _result_until := 0
var _sim: RouletteSim
var _ticks := 0
var _watch := 0.0
## Rotor clock: the segment started at this host msec with these values.
var _seg_msec := 0

# Every peer.
var _view: Dictionary = {}
var _hud: Control
var _chairs: Array[Node3D] = []
var _rotor_start := 0.0
var _rotor_spin := 0.6
var _rotor_fix := 0.0
## Playback clock: seconds since the rotor segment started, as drawn here.
var _play_t := 0.0
var _live := false
var _spin_id_local := -1
var _last_usec := 0
## Ball snapshots: [t, r, angle (unwrapped), y] in wheel space.
var _snaps: Array[PackedFloat32Array] = []
var _settle_t := INF
var _rest_local := Vector3.ZERO
var _has_rest := false
var _revealed := true
var _reveal_age := 0.0
var _popped := true
var _click_sector := -1
var _click_wait := 0.0
## Local wager per chip (the HUD's chip value).
var chip_value := 10

# Built nodes.
var _wheel: Node3D
var _rotor: Node3D
var _ball: MeshInstance3D
var _chips_root: Node3D
var _chip_mms: Dictionary = {}
var _dolly: MeshInstance3D
var _lamp: Node3D
## Chips drawn now: [colour, local xform, lost, seat]; leaving ones also
## carry where they slide to.
var _chip_rows: Array = []
var _leaving_rows: Array = []
var _leave_age := 0.0
var _drops: Dictionary = {}
var _chips_dirty := false

static var _zones: Dictionary = {}
static var _chip_mesh: Mesh
static var _chip_mats: Array[Material] = []


func _ready() -> void:
	add_to_group(GROUP)
	collision_layer = 1
	collision_mask = 0
	chip_value = maxi(min_chip, CHIP_VALUES[0])
	_wheel = get_node_or_null(^"Wheel") as Node3D
	_build_wheel()
	_chips_root = Node3D.new()
	_chips_root.name = "Chips"
	add_child(_chips_root)
	var interact := Interactable.new()
	interact.name = "Interactable"
	interact.display_name = "Roulette"
	interact.verb = "Play"
	interact.max_distance = 3.4
	interact.punch_on_interact = false
	interact.prompt_provider = _prompt
	interact.info_provider = func(who: Node) -> bool: return _free_seat_count() == 0 or (who is Player and (who as Player).hands_full_for_seat())
	var hit := CollisionShape3D.new()
	var hit_shape := BoxShape3D.new()
	hit_shape.size = Vector3(3.3, 1.5, 6.6)
	hit.shape = hit_shape
	hit.position = Vector3(-0.3, 0.75, 0.0)
	interact.add_child(hit)
	add_child(interact)
	interact.interacted.connect(_on_interacted)
	tree_exiting.connect(_kick)
	_bind_chairs.call_deferred()
	_find_lamp()
	_rotor_start = randf() * TAU
	_rest_local = _pocket_rest(randi() % RouletteSim.POCKETS)
	_has_rest = true
	_seg_msec = Time.get_ticks_msec()
	_view = _make_view()
	set_physics_process(false)
	_wake()
	if not NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		_ask_view.call_deferred()


func _prompt(who: Node) -> String:
	if _free_seat_count() == 0:
		return "Roulette (table full)"
	if who is Player and (who as Player).hands_full_for_seat():
		return Player.SEAT_HANDS_FULL_TEXT
	return "Play roulette"


# --------------------------------------------------------------------------
# Seats
# --------------------------------------------------------------------------

func _bind_chairs() -> void:
	_chairs.clear()
	for path: NodePath in chair_paths:
		var chair := get_node_or_null(path) as Node3D
		if chair == null:
			continue
		# The table seats players itself: the chair's own E and NPC seat
		# pickers stay off it.
		chair.remove_from_group(Couch.GROUP)
		for node: Node in chair.find_children("*", "Interactable", true, false):
			(node as Interactable).enabled = false
		_chairs.append(chair)
	if _chairs.is_empty():
		_build_chairs()
	var n := _chairs.size()
	if _seats.size() != n:
		_seats.resize(n)
		_colors.resize(n)
		_colors.fill(-1)
		_ready_flags.resize(n)
		_bet_peer.resize(n)
		_staked.resize(n)
		_paid.resize(n)
		_bets.clear()
		for i in n:
			_bets.append({})


## Three chairs along the +X side, facing the felt (a table placed without
## authored chairs).
func _build_chairs() -> void:
	var scene := load(CHAIR_MODEL) as PackedScene
	for i in 3:
		var holder := Node3D.new()
		holder.name = "Chair_%d" % i
		holder.transform = Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(1.75, 0.0, -1.8 + 1.8 * i))
		add_child(holder)
		if scene != null:
			holder.add_child(scene.instantiate())
		var sit := Marker3D.new()
		sit.name = "Sit"
		sit.position = Vector3(0.0, 0.48, -0.04)
		holder.add_child(sit)
		_chairs.append(holder)


## The pendant lamp hanging over the felt (the casino hangs one there). It is
## found before the interior bakes its decor and tagged as a fixture, so it
## stays its own node: the seated player's raised view hides it on that
## screen only ([RouletteHud]); its spot light stays on.
func _find_lamp() -> void:
	var scope := owner if owner != null else get_parent()
	if scope == null:
		return
	var felt := to_global(Vector3(-0.3, FELT_Y, 0.0))
	var best := LAMP_REACH
	for node: Node in scope.find_children("*", "Node3D", true, true):
		var lamp := node as Node3D
		if not lamp.scene_file_path.ends_with(LAMP_MODEL):
			continue
		var at := lamp.global_position
		var flat := Vector2(at.x - felt.x, at.z - felt.z).length()
		if flat < best and at.y - felt.y > LAMP_RISE.x and at.y - felt.y < LAMP_RISE.y:
			best = flat
			_lamp = lamp
	if _lamp != null:
		_lamp.set_meta(BuildingInterior.SHOP_FIXTURE, GROUP)


## The pendant over this table, if it stayed its own node (for the HUD).
func pendant_lamp() -> Node3D:
	return _lamp if _lamp != null and is_instance_valid(_lamp) and _lamp.is_inside_tree() else null


func seat_count() -> int:
	return _chairs.size()


func sit_transform(slot: int = 0) -> Transform3D:
	if slot < 0 or slot >= _chairs.size():
		return global_transform
	var chair := _chairs[slot]
	if chair.has_method(&"sit_transform"):
		return chair.call(&"sit_transform", 0)
	var sit := chair.get_node_or_null(^"Sit") as Node3D
	return sit.global_transform if sit != null else chair.global_transform


func stand_position(slot: int = 0) -> Vector3:
	if slot >= 0 and slot < _chairs.size():
		var chair := _chairs[slot]
		if chair.has_method(&"stand_position"):
			return chair.call(&"stand_position")
		return chair.global_position + chair.global_basis.z * 0.7
	return global_position + global_basis.x * 2.4


func seat_of(peer: int) -> int:
	return _seats.find(peer) if peer != 0 else -1


func seat_pitch() -> float:
	return -0.5


func _seat_free(i: int) -> bool:
	return _seats[i] == 0 and (_phase == Phase.BETTING or _bet_peer[i] == 0)


func _free_seat_count() -> int:
	var n := 0
	for i in _seats.size():
		if _seat_free(i):
			n += 1
	return n


func release_sitter(peer: int) -> void:
	var i := seat_of(peer)
	if i >= 0:
		_free_seat(i)


func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null or p.is_sitting() or not NetUtil.is_server(self):
		return
	_server_sit(p.peer_id)


# --------------------------------------------------------------------------
# Felt zones
# --------------------------------------------------------------------------

## Every bet's box on the felt, in table space: id -> Rect2 over (x, z).
static func zones() -> Dictionary:
	if not _zones.is_empty():
		return _zones
	for n in range(1, 37):
		@warning_ignore("integer_division")
		var col := (n - 1) / 3
		var row := 2 - (n - 1) % 3
		_zones[n] = _rect(GRID_U[col], GRID_U[col + 1], ROWS_V[row], ROWS_V[row + 1])
	_zones[0] = _rect(ZERO_U, GRID_U[0], ZERO_SPLIT_V, ROWS_V[3])
	for k in 3:
		_zones[COLUMN_1 + k] = _rect(GRID_U[12], COLUMN_U, ROWS_V[2 - k], ROWS_V[3 - k])
		_zones[DOZEN_1 + k] = _rect(GRID_U[4 * k], GRID_U[4 * k + 4], ROWS_V[3], DOZEN_V)
	var outside: Array[int] = [LOW, EVEN, RED, BLACK, ODD, HIGH]
	for k in 6:
		_zones[outside[k]] = _rect(GRID_U[2 * k], GRID_U[2 * k + 2], DOZEN_V, OUTSIDE_V)
	return _zones


static func _rect(u0: int, u1: int, v0: int, v1: int) -> Rect2:
	var x0 := (float(v0) - V0) / V_PER_M
	var x1 := (float(v1) - V0) / V_PER_M
	var z0 := (U0 - float(u1)) / U_PER_M
	var z1 := (U0 - float(u0)) / U_PER_M
	return Rect2(Vector2(x0, z0), Vector2(x1 - x0, z1 - z0))


## The bet under table-space felt point [param xz] (x, z), or -1.
static func zone_at_local(xz: Vector2) -> int:
	var all := zones()
	for id: int in all:
		if (all[id] as Rect2).has_point(xz):
			return id
	return -1


static func zone_centre(id: int) -> Vector3:
	var rect: Rect2 = zones().get(id, Rect2())
	var c := rect.get_center()
	return Vector3(c.x, FELT_Y, c.y)


static func zone_name(id: int) -> String:
	if id >= 0 and id <= 36:
		return str(id)
	match id:
		RED:
			return "Red"
		BLACK:
			return "Black"
		EVEN:
			return "Even"
		ODD:
			return "Odd"
		LOW:
			return "1 to 18"
		HIGH:
			return "19 to 36"
	if id >= DOZEN_1 and id < DOZEN_1 + 3:
		return ["1st 12", "2nd 12", "3rd 12"][id - DOZEN_1]
	if id >= COLUMN_1 and id < COLUMN_1 + 3:
		return ["1st column", "2nd column", "3rd column"][id - COLUMN_1]
	return "?"


## Win multiple on top of the stake: 35 straight, 2 dozens / columns, 1 even money.
static func zone_pays(id: int) -> int:
	if id >= 0 and id <= 36:
		return 35
	if id >= DOZEN_1 and id < COLUMN_1 + 3:
		return 2
	return 1


static func zone_wins(id: int, n: int) -> bool:
	if n < 0 or n > 36:
		return false
	if id >= 0 and id <= 36:
		return id == n
	if n == 0:
		return false
	match id:
		RED:
			return RouletteSim.is_red(n)
		BLACK:
			return not RouletteSim.is_red(n)
		EVEN:
			return n % 2 == 0
		ODD:
			return n % 2 == 1
		LOW:
			return n <= 18
		HIGH:
			return n >= 19
	if id >= DOZEN_1 and id < DOZEN_1 + 3:
		@warning_ignore("integer_division")
		return (n - 1) / 12 == id - DOZEN_1
	if id >= COLUMN_1 and id < COLUMN_1 + 3:
		return (n - 1) % 3 == id - COLUMN_1
	return false


## What a bet of [param stake] on [param id] returns for [param n] (stake
## included; 0 for a loss).
static func payout(id: int, stake: int, n: int) -> int:
	return stake * (zone_pays(id) + 1) if zone_wins(id, n) else 0


# --------------------------------------------------------------------------
# Client actions (HUD)
# --------------------------------------------------------------------------

func client_place(zone: int) -> void:
	if zone < 0 or not can_bet():
		return
	_send(&"request_place", [zone, chip_value])


func client_take(zone: int) -> void:
	if zone < 0 or not can_bet():
		return
	_send(&"request_take", [zone])


func client_ready() -> void:
	if local_seat() >= 0:
		_send(&"request_set_ready", [])


func client_leave() -> void:
	_send(&"request_leave", [])


func chip_values() -> Array[int]:
	return CHIP_VALUES


func client_chip_step(dir: int) -> void:
	var i := CHIP_VALUES.find(chip_value)
	if i < 0:
		i = 0
	chip_value = CHIP_VALUES[clampi(i + dir, 0, CHIP_VALUES.size() - 1)]
	Sfx.play_ui(&"ui_click", -14.0, 1.0 + 0.05 * float(i + dir))
	if _hud != null:
		_hud.call(&"refresh")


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


func phase() -> int:
	return int(_view.get("phase", 0))


func can_bet() -> bool:
	var i := local_seat()
	if i < 0 or phase() != Phase.BETTING:
		return false
	var flags: PackedInt32Array = _view.get("ready", PackedInt32Array())
	return i >= flags.size() or flags[i] == 0


func is_ready() -> bool:
	var i := local_seat()
	var flags: PackedInt32Array = _view.get("ready", PackedInt32Array())
	return i >= 0 and i < flags.size() and flags[i] != 0


func seat_color(i: int) -> Color:
	var colors: PackedInt32Array = _view.get("colors", PackedInt32Array())
	if i < 0 or i >= colors.size() or colors[i] < 0:
		return Color.WHITE
	return COLORS[colors[i] % COLORS.size()]


func my_color() -> Color:
	return seat_color(local_seat())


## Your chips on [param zone] (stake), and on the whole felt.
func my_stake_on(zone: int) -> int:
	var i := local_seat()
	var bets: Array = _view.get("bets", [])
	if i < 0 or i >= bets.size():
		return 0
	var total := 0
	for v: int in (bets[i] as Dictionary).get(zone, PackedInt32Array()):
		total += v
	return total


func my_stake() -> int:
	var i := local_seat()
	var bets: Array = _view.get("bets", [])
	return _seat_stake(bets[i]) if i >= 0 and i < bets.size() else 0


static func _seat_stake(bets: Dictionary) -> int:
	var total := 0
	for zone: int in bets:
		for v: int in bets[zone]:
			total += v
	return total


## The number on the felt now (once this peer's ball has landed), else -1.
func shown_result() -> int:
	if not _revealed:
		return -1
	return int(_view.get("result", -1))


## What the local seat got back this spin (stake included), once landed.
func my_payout() -> int:
	var i := local_seat()
	var paid: PackedInt32Array = _view.get("paid", PackedInt32Array())
	return paid[i] if _revealed and i >= 0 and i < paid.size() else 0


func my_staked() -> int:
	var i := local_seat()
	var staked: PackedInt32Array = _view.get("staked", PackedInt32Array())
	return staked[i] if i >= 0 and i < staked.size() else 0


func spin_in() -> float:
	return float(_view.get("spin_in", 0.0))


func _local_peer() -> int:
	var p := UIManager.local_player as Player
	return p.peer_id if p != null else 1


## Table-space felt hit of a world ray, or -1.
func zone_from_ray(origin: Vector3, dir: Vector3) -> int:
	var o := to_local(origin)
	var d := global_basis.inverse() * dir
	if absf(d.y) < 0.0001:
		return -1
	var t := (FELT_Y - o.y) / d.y
	if t <= 0.0:
		return -1
	var hit := o + d * t
	return zone_at_local(Vector2(hit.x, hit.z))


## World corners of [param zone]'s box on the felt (for the hover brackets).
func zone_corners(zone: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	var rect: Rect2 = zones().get(zone, Rect2())
	if rect.size == Vector2.ZERO:
		return out
	for i in 8:
		var x := rect.position.x if i & 1 == 0 else rect.end.x
		var z := rect.position.y if i & 2 == 0 else rect.end.y
		var y := FELT_Y + (0.0 if i & 4 == 0 else 0.02)
		out.append(to_global(Vector3(x, y, z)))
	return out


## The raised betting view: up over the +X (player) side, looking across the
## felt. It stays under the pendant lamp's shade (the casino hangs one over
## the middle of the table) and [method betting_fov] widens to fit the table.
func betting_view() -> Transform3D:
	return global_transform * Transform3D(Basis.looking_at(BET_VIEW_AT - BET_VIEW_EYE, Vector3.UP),
		BET_VIEW_EYE)


## Vertical field of view (degrees) that fits the table's length (the layout
## and the wheel) across a screen of [param aspect].
func betting_fov(aspect: float) -> float:
	var depth := BET_VIEW_EYE.distance_to(BET_VIEW_AT)
	var half_h := atan(BET_VIEW_HALF_WIDTH / depth)
	return clampf(rad_to_deg(2.0 * atan(tan(half_h) / maxf(aspect, 0.5))), 50.0, 78.0)


## The spin view: close over the wheel from the same side, so the ball reads.
func wheel_view(fov: float) -> Transform3D:
	if _wheel == null:
		return betting_view()
	var pitch := deg_to_rad(62.0)
	var dist := 0.78 / tan(deg_to_rad(fov) * 0.5)
	var target := _wheel.position + Vector3(0.0, -0.12, 0.0)
	var eye := target + Vector3(cos(pitch), sin(pitch), 0.0) * dist
	return global_transform * Transform3D(Basis.looking_at(target - eye, Vector3.UP), eye)


## The seated view should be on the wheel: a spin is running, or its ball
## landed under a second ago.
func watching_wheel() -> bool:
	if phase() == Phase.BETTING:
		return false
	if not _revealed:
		return phase() == Phase.SPINNING
	return _reveal_age < POP_DELAY - 0.6


# --------------------------------------------------------------------------
# Server
# --------------------------------------------------------------------------

func _sender() -> int:
	var id := multiplayer.get_remote_sender_id()
	return 1 if id == 0 else id


func _near(p: Player) -> bool:
	return p != null and p.global_position.distance_to(global_position) <= SEAT_RANGE + 2.0


@rpc("any_peer", "call_remote", "reliable")
func request_sit() -> void:
	if NetUtil.is_server(self):
		_server_sit(_sender())


func _server_sit(peer: int) -> void:
	var p := NetUtil.player_for_peer(peer)
	if not _near(p) or _seats.is_empty():
		return
	if p.hands_full_for_seat() and seat_of(peer) < 0:
		_tell(peer, Player.SEAT_HANDS_FULL_TEXT)
		return
	var slot := seat_of(peer)
	if slot < 0:
		var best := INF
		for i in _seats.size():
			if not _seat_free(i):
				continue
			var d := p.global_position.distance_to(sit_transform(i).origin)
			if d < best:
				best = d
				slot = i
	if slot < 0:
		_tell(peer, "This table is full.")
		return
	if _seats[slot] != peer:
		_seats[slot] = peer
		_ready_flags[slot] = 0
		if _phase == Phase.BETTING:
			_bets[slot] = {}
		_colors[slot] = _pick_color(slot)
	if peer == 1 or multiplayer.multiplayer_peer == null:
		_rpc_seat(slot)
	else:
		_rpc_seat.rpc_id(peer, slot)
	_awake_server()
	_push()


## A random chip colour no other seat at the table is using.
func _pick_color(slot: int) -> int:
	var free: Array[int] = []
	for c in COLORS.size():
		var used := false
		for i in _colors.size():
			if i != slot and _colors[i] == c and (_seats[i] != 0 or _bet_peer[i] != 0):
				used = true
		if not used:
			free.append(c)
	return free.pick_random() if not free.is_empty() else slot % COLORS.size()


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
func request_place(zone: int, value: int) -> void:
	if not NetUtil.is_server(self):
		return
	var peer := _sender()
	var i := seat_of(peer)
	var p := NetUtil.player_for_peer(peer)
	if i < 0 or not _near(p) or _phase != Phase.BETTING or _ready_flags[i] != 0:
		return
	if not zones().has(zone) or not CHIP_VALUES.has(value) or value < min_chip:
		return
	var bets: Dictionary = _bets[i]
	var chips: PackedInt32Array = bets.get(zone, PackedInt32Array())
	var on_zone := 0
	for v in chips:
		on_zone += v
	var chip_count := 0
	for z: int in bets:
		chip_count += (bets[z] as PackedInt32Array).size()
	if on_zone + value > ZONE_LIMIT:
		_tell(peer, "Table limit is %s a bet." % GameState.format_money(ZONE_LIMIT))
		return
	if chip_count >= SEAT_CHIP_LIMIT:
		_tell(peer, "That's enough chips.")
		return
	if _seat_stake(bets) + value > GameState.cash_count(p):
		_tell(peer, "Need %s in cash." % GameState.format_money(_seat_stake(bets) + value))
		return
	chips.append(value)
	bets[zone] = chips
	_fx_chip()
	_push()


@rpc("any_peer", "call_remote", "reliable")
func request_take(zone: int) -> void:
	if not NetUtil.is_server(self):
		return
	var i := seat_of(_sender())
	if i < 0 or _phase != Phase.BETTING or _ready_flags[i] != 0:
		return
	var bets: Dictionary = _bets[i]
	var chips: PackedInt32Array = bets.get(zone, PackedInt32Array())
	if chips.is_empty():
		return
	chips.resize(chips.size() - 1)
	if chips.is_empty():
		bets.erase(zone)
	else:
		bets[zone] = chips
	_fx_chip()
	_push()


@rpc("any_peer", "call_remote", "reliable")
func request_set_ready() -> void:
	if not NetUtil.is_server(self):
		return
	var peer := _sender()
	var i := seat_of(peer)
	if i < 0 or _phase != Phase.BETTING:
		return
	if _ready_flags[i] != 0:
		_ready_flags[i] = 0
		_push()
		return
	if (_bets[i] as Dictionary).is_empty():
		_tell(peer, "Put some chips down first.")
		return
	_ready_flags[i] = 1
	if _spin_at == 0:
		_spin_at = Time.get_ticks_msec() + int(BET_WINDOW * 1000.0)
	var waiting := false
	for j in _seats.size():
		if _seats[j] != 0 and _ready_flags[j] == 0:
			waiting = true
	if waiting:
		_push()
	else:
		_start_spin()


@rpc("any_peer", "call_remote", "reliable")
func request_leave() -> void:
	if not NetUtil.is_server(self):
		return
	var i := seat_of(_sender())
	if i >= 0:
		_free_seat(i)


## Server: seat [param i] empties. Before a spin its chips just come off (the
## stake was never taken); during one they ride on for that player.
func _free_seat(i: int) -> void:
	var peer := _seats[i]
	_seats[i] = 0
	_ready_flags[i] = 0
	if _phase == Phase.BETTING:
		_bets[i] = {}
		_colors[i] = -1
	_check_all_ready()
	_push()
	if peer != 0:
		if peer == 1 or multiplayer.multiplayer_peer == null:
			_rpc_stand()
		else:
			_rpc_stand.rpc_id(peer)


## A leaver may have been the last one holding the spin up.
func _check_all_ready() -> void:
	if _phase != Phase.BETTING:
		return
	var any_ready := false
	for j in _seats.size():
		if _seats[j] != 0 and _ready_flags[j] == 0:
			return
		any_ready = any_ready or (_seats[j] != 0 and _ready_flags[j] != 0)
	if any_ready:
		_start_spin.call_deferred()
	elif _spin_at != 0:
		_spin_at = 0


@rpc("any_peer", "call_remote", "reliable")
func _rpc_stand() -> void:
	if not NetUtil.from_server(self):
		return
	var p := UIManager.local_player as Player
	if p != null and p.is_sitting() and p.current_seat() == self:
		p.force_stand()


func _start_spin() -> void:
	if _phase != Phase.BETTING:
		return
	_spin_at = 0
	var any := false
	for i in _seats.size():
		_staked[i] = 0
		_paid[i] = 0
		_bet_peer[i] = 0
		var bets: Dictionary = _bets[i]
		if bets.is_empty():
			continue
		var total := _seat_stake(bets)
		var p := NetUtil.player_for_peer(_seats[i])
		if p == null or not GameState.try_spend(total, p):
			if p != null:
				_tell(p.peer_id, "Not enough cash for your chips.")
			_bets[i] = {}
			continue
		_staked[i] = total
		_bet_peer[i] = _seats[i]
		any = true
	if not any:
		_ready_flags.fill(0)
		_push()
		return
	_phase = Phase.SPINNING
	_spin_id += 1
	_result = -1
	_ready_flags.fill(0)
	# The rotor carries on from where it is, with a fresh push.
	var now_angle := RouletteSim.rotor_angle_at(_rotor_start, _rotor_spin, _host_seg_t())
	var spin := randf_range(2.2, 3.2) * (1.0 if randf() < 0.5 else -1.0)
	_sim = RouletteSim.new()
	_sim.launch(randf() * TAU, randf_range(2.8, 3.5), wrapf(now_angle, -PI, PI), spin, randi())
	_seg_msec = Time.get_ticks_msec()
	_ticks = 0
	_awake_server()
	if multiplayer.multiplayer_peer == null:
		_rpc_spin(_spin_id, _sim.rotor_start, _sim.rotor_spin, _sim.pos)
	else:
		_rpc_spin.rpc(_spin_id, _sim.rotor_start, _sim.rotor_spin, _sim.pos)
	_push()


func _host_seg_t() -> float:
	return float(Time.get_ticks_msec() - _seg_msec) / 1000.0


## Server: the ball has come to rest. Pay every seat that bet.
func _settle_round() -> void:
	_result = _sim.pocket
	for i in _seats.size():
		if _staked[i] <= 0:
			continue
		var total := 0
		var bets: Dictionary = _bets[i]
		for zone: int in bets:
			var stake := 0
			for v: int in bets[zone]:
				stake += v
			total += payout(zone, stake, _result)
		_paid[i] = total
		var p := NetUtil.player_for_peer(_bet_peer[i])
		if total > 0 and p != null:
			# Only the winnings count as earned; the stake was the player's.
			GameState.add_money(total, p, false)
			GameState.note_earned(total - _staked[i])
	_phase = Phase.RESULT
	_result_until = Time.get_ticks_msec() + int((RESULT_HOLD + PLAYBACK_DELAY) * 1000.0)
	var rest := _sim.rest_local
	if multiplayer.multiplayer_peer == null:
		_rpc_settled(_spin_id, _sim.time, rest, _result)
	else:
		_rpc_settled.rpc(_spin_id, _sim.time, rest, _result)
	_push()


func _new_round() -> void:
	_phase = Phase.BETTING
	_spin_at = 0
	_result = -1
	for i in _seats.size():
		_bets[i] = {}
		_ready_flags[i] = 0
		_staked[i] = 0
		_paid[i] = 0
		_bet_peer[i] = 0
		if _seats[i] == 0:
			_colors[i] = -1
	_push()


## Server: force [param n] as the next result without a spin (smoke tests):
## takes the stakes, pays and shows it like a landed ball.
func debug_settle(n: int) -> void:
	if not NetUtil.is_server(self) or _phase != Phase.BETTING:
		return
	_start_spin()
	if _sim == null or _phase != Phase.SPINNING:
		return
	_sim.settled = true
	_sim.pocket = n
	_sim.rest_local = _pocket_rest(RouletteSim.WHEEL.find(n))
	_settle_round()


func _physics_process(delta: float) -> void:
	if not NetUtil.is_server(self):
		set_physics_process(false)
		return
	var now := Time.get_ticks_msec()
	match _phase:
		Phase.BETTING:
			if _spin_at != 0 and now >= _spin_at:
				_start_spin()
		Phase.SPINNING:
			_tick_sim()
		Phase.RESULT:
			if now >= _result_until:
				_new_round()
	_watch -= delta
	if _watch <= 0.0:
		_watch = 1.0
		var anyone := false
		for i in _seats.size():
			if _seats[i] != 0 and not _near(NetUtil.player_for_peer(_seats[i])):
				_free_seat(i)
			anyone = anyone or _seats[i] != 0
		if not anyone and _phase == Phase.BETTING and _spin_at == 0:
			set_physics_process(false)


func _awake_server() -> void:
	if NetUtil.is_server(self):
		set_physics_process(true)


## Server: run the ball up to now (wall clock, so a slow frame catches up),
## stream it, settle when it rests.
func _tick_sim() -> void:
	if _sim == null:
		return
	var until := _host_seg_t()
	var steps := 0
	while _sim.time < until and steps < 120:
		steps += 1
		if not _sim.step():
			break
	_ticks += 1
	_push_snapshot(_sim.time, _sim.pos)
	if _ticks % SNAPSHOT_TICKS == 0 and multiplayer.multiplayer_peer != null:
		_rpc_ball.rpc(_spin_id, _sim.time, _sim.pos)
	if _sim.settled:
		_settle_round()


func _kick() -> void:
	_close_hud()
	if NetUtil.is_server(self):
		for i in _seats.size():
			if _seats[i] != 0:
				_free_seat(i)


# --------------------------------------------------------------------------
# Replication
# --------------------------------------------------------------------------

func _make_view() -> Dictionary:
	var spin_in := 0.0
	if _spin_at != 0:
		spin_in = maxf(0.0, float(_spin_at - Time.get_ticks_msec()) / 1000.0)
	return {
		"phase": int(_phase),
		"seats": _seats.duplicate(),
		"colors": _colors.duplicate(),
		"ready": _ready_flags.duplicate(),
		"bets": _bets.duplicate(true),
		"staked": _staked.duplicate(),
		"paid": _paid.duplicate(),
		"result": _result,
		"spin_id": _spin_id,
		"spin_in": spin_in,
		"rotor_start": _rotor_start,
		"rotor_spin": _rotor_spin,
		"seg_t": _host_seg_t(),
		"rest": _rest_local,
		"has_rest": _has_rest,
		"settle_t": _sim.time if _sim != null and _sim.settled else -1.0,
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
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	if _phase == Phase.SPINNING and _sim != null:
		# Mid-spin: no launch point; the view's clock and the stream take over.
		_rpc_spin.rpc_id(peer, _spin_id, _sim.rotor_start, _sim.rotor_spin, Vector3.INF)
	_rpc_view.rpc_id(peer, _make_view())


@rpc("any_peer", "call_local", "reliable")
func _rpc_view(v: Dictionary) -> void:
	if not NetUtil.from_server(self):
		return
	var old_phase := int(_view.get("phase", 0))
	var old_bets: Array = _view.get("bets", [])
	_view = v
	_rotor_start = float(v.get("rotor_start", _rotor_start))
	_rotor_spin = float(v.get("rotor_spin", _rotor_spin))
	if not NetUtil.is_server(self):
		# A late joiner (or a drifted clock) takes the host's rotor time.
		var host_t := float(v.get("seg_t", _play_t)) - PLAYBACK_DELAY
		if absf(host_t - _play_t) > 0.3 and (not _live or _snaps.is_empty()):
			_play_t = host_t
	if bool(v.get("has_rest", false)) and not _live:
		_rest_local = v.get("rest", _rest_local)
		_has_rest = true
	var now_phase := int(v.get("phase", 0))
	if now_phase == Phase.RESULT and old_phase != Phase.RESULT and not _live:
		# Joined after the landing: show it as landed.
		_reveal(false)
	if now_phase == Phase.BETTING and old_phase == Phase.RESULT:
		_collect_chips(old_bets)
	if now_phase == Phase.BETTING:
		# The last number belongs to its round: left on, its sweep hid every
		# new chip laid on a bet that lost it until the next spin.
		_revealed = false
	if now_phase == Phase.SPINNING and old_phase != Phase.SPINNING:
		_revealed = false
		if _dolly != null:
			_dolly.visible = false
	_note_drops(old_bets, v.get("bets", []))
	_chips_dirty = true
	_wake()
	if _hud != null:
		_hud.call(&"refresh")


@rpc("any_peer", "call_local", "reliable")
func _rpc_spin(spin_id: int, rotor_start: float, rotor_spin: float, launch: Vector3) -> void:
	if not NetUtil.from_server(self):
		return
	_begin_playback(spin_id, rotor_start, rotor_spin, launch)


func _begin_playback(spin_id: int, rotor_start: float, rotor_spin: float, launch: Vector3) -> void:
	var drawn_before := _drawn_rotor()
	_spin_id_local = spin_id
	_rotor_start = rotor_start
	_rotor_spin = rotor_spin
	_play_t = -(PLAYBACK_DELAY if not NetUtil.is_server(self) else 1.0 / 60.0)
	# Whatever this peer's rotor showed eases onto the spin's own angle.
	_rotor_fix = 0.0
	_rotor_fix = wrapf(drawn_before - _drawn_rotor(), -PI, PI)
	_snaps.clear()
	_settle_t = INF
	_has_rest = false
	_live = true
	_revealed = false
	_click_sector = -1
	if launch.is_finite():
		_add_snap(0.0, launch)
	Sfx.play_at(&"billiard_cue", self, -14.0, 1.6)
	_wake()


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _rpc_ball(spin_id: int, t: float, pos: Vector3) -> void:
	if not NetUtil.from_server(self) or spin_id != _spin_id_local or not _live:
		return
	_add_snap(t, pos)


func _push_snapshot(t: float, pos: Vector3) -> void:
	if _live and _spin_id_local == _spin_id:
		_add_snap(t, pos)


func _add_snap(t: float, pos: Vector3) -> void:
	if not _snaps.is_empty() and t <= _snaps[_snaps.size() - 1][0]:
		return
	var a := RouletteSim.angle_of(pos)
	if not _snaps.is_empty():
		var prev: float = _snaps[_snaps.size() - 1][2]
		a = prev + wrapf(a - prev, -PI, PI)
	_snaps.append(PackedFloat32Array([t, Vector2(pos.x, pos.z).length(), a, pos.y]))
	# Keep a couple of seconds behind the playback point.
	while _snaps.size() > 4 and _snaps[1][0] < _play_t - 1.0:
		_snaps.remove_at(0)


@rpc("any_peer", "call_local", "reliable")
func _rpc_settled(spin_id: int, t: float, rest_local: Vector3, number: int) -> void:
	if not NetUtil.from_server(self) or spin_id != _spin_id_local:
		return
	_settle_t = t
	_rest_local = rest_local
	_has_rest = true
	# The last stretch runs from the newest snapshot into the resting spot.
	_add_snap(t, rest_local.rotated(Vector3.UP, RouletteSim.rotor_angle_at(_rotor_start, _rotor_spin, t)))
	_view["result"] = number
	_wake()


func _tell(peer: int, text: String) -> void:
	if peer == 1 or multiplayer.multiplayer_peer == null:
		UIManager.toast(text, UIManager.ToastKind.WARN)
	else:
		_rpc_tell.rpc_id(peer, text)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_tell(text: String) -> void:
	if NetUtil.from_server(self):
		UIManager.toast(text, UIManager.ToastKind.WARN)


func _fx_chip() -> void:
	if multiplayer.multiplayer_peer == null:
		_rpc_chip_fx()
	else:
		_rpc_chip_fx.rpc()


@rpc("any_peer", "call_local", "unreliable")
func _rpc_chip_fx() -> void:
	if NetUtil.from_server(self):
		Sfx.play_at(&"billiard_click", self, -12.0, randf_range(1.7, 2.0))


# --------------------------------------------------------------------------
# HUD
# --------------------------------------------------------------------------

func _open_hud() -> void:
	_close_hud()
	var hud := UIManager.hud_node()
	if hud == null:
		return
	_hud = HudScript.new()
	_hud.name = "RouletteHud"
	_hud.set(&"table", self)
	hud.add_child(_hud)


func _close_hud() -> void:
	if _hud != null and is_instance_valid(_hud):
		_hud.call(&"close")
	_hud = null


# --------------------------------------------------------------------------
# Every peer: wheel, ball, playback
# --------------------------------------------------------------------------

func _wake() -> void:
	set_process(true)


func _drawn_rotor() -> float:
	return RouletteSim.rotor_angle_at(_rotor_start, _rotor_spin, _play_t) + _rotor_fix


func _process(delta: float) -> void:
	# Wall time, so a table that slept (or a sleeping casino) wakes on time.
	var now := Time.get_ticks_usec()
	var dt := delta if _last_usec == 0 else float(now - _last_usec) / 1000000.0
	_last_usec = now
	_play_t += dt
	if _live and not _snaps.is_empty() and _settle_t == INF:
		var target: float = _snaps[_snaps.size() - 1][0] - (PLAYBACK_DELAY if not NetUtil.is_server(self) else 1.0 / 60.0)
		var lag := target - _play_t
		if lag > 0.75 or lag < -0.75:
			_play_t = target
		else:
			_play_t += lag * minf(1.0, delta * 2.0)
	elif not _live and NetUtil.is_server(self):
		_play_t = _host_seg_t()
	_rotor_fix = move_toward(_rotor_fix, 0.0, absf(_rotor_fix) * minf(1.0, delta * 1.5) + delta * 0.02)
	var rotor := _drawn_rotor()
	if _rotor != null:
		_rotor.rotation = Vector3(0.0, wrapf(rotor, -PI, PI), 0.0)
	_place_ball(rotor, delta)
	if _live and _play_t >= _settle_t:
		_live = false
		_reveal(true)
	if _revealed:
		_reveal_age += delta
		if not _popped and _reveal_age >= POP_DELAY:
			_popped = true
			_pop_wins()
	if _leaving_rows.size() > 0:
		_leave_age += delta
		if _leave_age > SWEEP_SECONDS + 0.05:
			_leaving_rows.clear()
		_chips_dirty = true
	var animating := not _leaving_rows.is_empty() or not _drops.is_empty() \
		or (_revealed and _reveal_age < SWEEP_DELAY + SWEEP_SECONDS + 0.1)
	if _chips_dirty or animating:
		_chips_dirty = false
		_draw_chips(delta)
	var spin_now := absf(RouletteSim.rotor_spin_at(_rotor_spin, _play_t))
	if not _live and not animating and spin_now < 0.002 and absf(_rotor_fix) < 0.001:
		# Asleep, the clock still counts: the next wake adds the time slept.
		set_process(false)


func _place_ball(rotor: float, delta: float) -> void:
	if _ball == null:
		return
	var at := Vector3.INF
	if _live and _play_t < _settle_t:
		at = _snap_at(_play_t)
	elif _has_rest:
		at = _rest_local.rotated(Vector3.UP, rotor)
	_ball.visible = at.is_finite()
	if not _ball.visible:
		return
	_ball.position = at
	# A click each time the ball crosses a fret in the pocket ring.
	_click_wait -= delta
	var local := at.rotated(Vector3.UP, -rotor)
	var r := Vector2(local.x, local.z).length()
	if _live and r < RouletteSim.POCKET_OUT + 0.01:
		var sector := floori((RouletteSim.angle_of(local) + RouletteSim.TEXTURE_TURN) / (TAU / RouletteSim.POCKETS) + 0.5)
		if _click_sector >= 0 and sector != _click_sector and _click_wait <= 0.0:
			_click_wait = 0.06
			Sfx.play_at(&"billiard_click", _ball, -16.0, randf_range(2.0, 2.4))
		_click_sector = sector


## Ball position at playback time [param t], interpolated round the wheel.
func _snap_at(t: float) -> Vector3:
	if _snaps.is_empty():
		return Vector3.INF
	var a: PackedFloat32Array = _snaps[0]
	var b := a
	if t <= a[0]:
		b = a
	else:
		for i in range(1, _snaps.size()):
			b = _snaps[i]
			if b[0] >= t:
				a = _snaps[i - 1]
				break
			a = b
	var k := 0.0 if b[0] <= a[0] else clampf((t - a[0]) / (b[0] - a[0]), 0.0, 1.0)
	var r := lerpf(a[1], b[1], k)
	var ang := lerpf(a[2], b[2], k)
	return RouletteSim.dir_of(ang) * r + Vector3.UP * lerpf(a[3], b[3], k)


## Wheel-space rest spot in pocket [param index]'s middle (rotor frame).
static func _pocket_rest(index: int) -> Vector3:
	var r := 0.315
	return RouletteSim.dir_of(RouletteSim.pocket_angle(index)) * r \
		+ Vector3.UP * (RouletteSim.POCKET_FLOOR + RouletteSim.BALL_RADIUS)


## This peer's ball has landed (or it joined after): the number shows (HUD,
## the dolly on the felt); [constant POP_DELAY] later the wins pop and the
## losers are swept.
func _reveal(fx: bool) -> void:
	if _revealed:
		return
	_revealed = true
	_reveal_age = 0.0 if fx else SWEEP_DELAY + SWEEP_SECONDS
	_popped = not fx
	_chips_dirty = true
	_wake()
	var n := int(_view.get("result", -1))
	if n < 0:
		return
	_place_dolly(n)
	if _hud != null:
		_hud.call(&"refresh")
	if fx and can_process():
		Sfx.play_at(&"slot_stop", self, -10.0, 1.3)


## Each winning bet floats its win in the owner's chip colour, with confetti.
func _pop_wins() -> void:
	var n := int(_view.get("result", -1))
	if n < 0 or not can_process():
		return
	var bets: Array = _view.get("bets", [])
	var mine := local_seat()
	var won_here := false
	for i in bets.size():
		var color := seat_color(i)
		for zone: int in (bets[i] as Dictionary):
			var stake := 0
			for v: int in (bets[i] as Dictionary)[zone]:
				stake += v
			var back := payout(zone, stake, n)
			if back <= 0:
				continue
			var top := _stack_top(i, zone) + Vector3.UP * 0.1
			var pop := SlotMachine.win_pop(self, top, "+%s" % GameState.format_money(back - stake), color,
				0.45, 0.8)
			pop.name = "WinPop%d_%d" % [i, zone]
			var burst := SlotMachine.win_burst(self, top, Vector3.UP, Vector3(0.08, 0.02, 0.08), 40)
			burst.name = "WinBurst%d_%d" % [i, zone]
			won_here = won_here or i == mine
	if won_here:
		Sfx.play_at(&"slot_win", self, -6.0)


func _place_dolly(n: int) -> void:
	if _dolly == null:
		_dolly = MeshInstance3D.new()
		_dolly.name = "Dolly"
		var mesh := CylinderMesh.new()
		mesh.top_radius = 0.03
		mesh.bottom_radius = 0.042
		mesh.height = 0.07
		mesh.radial_segments = 10
		mesh.rings = 1
		_dolly.mesh = mesh
		_dolly.material_override = RetroStyle.material(Color(0.95, 0.88, 0.62), RetroStyle.TextureKind.FLAT,
			Vector2.ONE, 0.35)
		_dolly.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_dolly)
	var top := FELT_Y
	var bets: Array = _view.get("bets", [])
	for i in bets.size():
		if (bets[i] as Dictionary).has(n):
			top = maxf(top, _stack_top(i, n).y)
	var c := zone_centre(n)
	_dolly.position = Vector3(c.x, top + 0.035, c.z)
	_dolly.visible = true


# --------------------------------------------------------------------------
# Chips on the felt (every peer)
# --------------------------------------------------------------------------

## Stack spots inside a bet's box when several seats share it.
const STACK_SPOTS: Array[Vector2] = [Vector2(-0.06, -0.062), Vector2(0.06, 0.062),
	Vector2(-0.06, 0.062), Vector2(0.06, -0.062), Vector2.ZERO]


func _chip_height() -> float:
	return 0.00469 * CHIP_THICK


## Seats with chips on [param zone], in seat order.
func _sharing(zone: int) -> Array[int]:
	var out: Array[int] = []
	var bets: Array = _view.get("bets", [])
	for i in bets.size():
		if (bets[i] as Dictionary).has(zone):
			out.append(i)
	return out


func _stack_base(seat: int, zone: int) -> Vector3:
	var c := zone_centre(zone)
	var sharing := _sharing(zone)
	if sharing.size() > 1:
		var spot := STACK_SPOTS[maxi(0, sharing.find(seat)) % STACK_SPOTS.size()]
		c += Vector3(spot.x, 0.0, spot.y)
	return c


func _stack_top(seat: int, zone: int) -> Vector3:
	var bets: Array = _view.get("bets", [])
	var count := 0
	if seat < bets.size():
		count = ((bets[seat] as Dictionary).get(zone, PackedInt32Array()) as PackedInt32Array).size()
	return _stack_base(seat, zone) + Vector3.UP * _chip_height() * float(mini(count, CHIP_STACK_SHOWN))


## The top chip of a stack that just grew drops in.
func _note_drops(old_bets: Array, new_bets: Array) -> void:
	for i in new_bets.size():
		var now: Dictionary = new_bets[i]
		var was: Dictionary = old_bets[i] if i < old_bets.size() else {}
		for zone: int in now:
			var n := (now[zone] as PackedInt32Array).size()
			var m := (was.get(zone, PackedInt32Array()) as PackedInt32Array).size()
			if n > m:
				_drops["%d:%d" % [i, zone]] = 0.0


## Chips left on the felt at the end of a round slide off to the dealer.
func _collect_chips(old_bets: Array) -> void:
	_leaving_rows.clear()
	_leave_age = 0.0
	if not old_bets.is_empty():
		for row: Array in _chip_rows:
			if bool(row[2]):
				continue
			# A paid bet goes back toward its player.
			var to := to_local(stand_position(int(row[3])))
			_leaving_rows.append([row[0], row[1], to])
	if _dolly != null:
		_dolly.visible = false


func _draw_chips(delta: float) -> void:
	var bets: Array = _view.get("bets", [])
	var result := shown_result()
	var sweep := 0.0
	if result >= 0:
		sweep = clampf((_reveal_age - SWEEP_DELAY) / SWEEP_SECONDS, 0.0, 1.0)
	for key: String in _drops.keys():
		_drops[key] = float(_drops[key]) + delta
		if float(_drops[key]) >= DROP_SECONDS:
			_drops.erase(key)
	var per_color: Dictionary = {}
	_chip_rows.clear()
	var h := _chip_height()
	for i in bets.size():
		var color := -1
		var colors: PackedInt32Array = _view.get("colors", PackedInt32Array())
		if i < colors.size():
			color = colors[i]
		if color < 0:
			color = i % COLORS.size()
		for zone: int in (bets[i] as Dictionary):
			var chips: PackedInt32Array = (bets[i] as Dictionary)[zone]
			var base := _stack_base(i, zone)
			var lost := result >= 0 and not zone_wins(zone, result)
			var shown := mini(chips.size(), CHIP_STACK_SHOWN)
			var drop_key := "%d:%d" % [i, zone]
			for k in shown:
				var seed_value := hash(Vector3i(i, zone, k))
				var jitter := Vector3(float(seed_value % 9 - 4) * 0.0012, 0.0,
					float((seed_value >> 4) % 9 - 4) * 0.0012)
				var at := base + jitter + Vector3.UP * (h * (float(k) + 0.5))
				if k == shown - 1 and _drops.has(drop_key):
					at.y += 0.05 * (1.0 - float(_drops[drop_key]) / DROP_SECONDS)
				var basis := Basis(Vector3.UP, float((seed_value >> 8) % 628) * 0.01).scaled(Vector3(CHIP_SCALE, CHIP_THICK, CHIP_SCALE))
				var xf := Transform3D(basis, at)
				_chip_rows.append([color, xf, lost, i])
				if lost:
					if sweep >= 1.0:
						continue
					xf = _swept(xf, Vector3(0.0, FELT_Y, 3.6), sweep)
				(per_color.get_or_add(color, []) as Array).append(xf)
	if not _leaving_rows.is_empty():
		var k := clampf(_leave_age / SWEEP_SECONDS, 0.0, 1.0)
		for row: Array in _leaving_rows:
			if k < 1.0:
				(per_color.get_or_add(int(row[0]), []) as Array).append(_swept(row[1], row[2] as Vector3, k))
	_fill_chip_meshes(per_color)


func _swept(xf: Transform3D, to: Vector3, k: float) -> Transform3D:
	var e := k * k * (3.0 - 2.0 * k)
	var at := xf.origin.lerp(Vector3(to.x, xf.origin.y, to.z), e)
	return Transform3D(xf.basis.scaled(Vector3.ONE * maxf(0.001, 1.0 - e)), at)


func _fill_chip_meshes(per_color: Dictionary) -> void:
	for color: int in _chip_mms:
		if not per_color.has(color):
			(_chip_mms[color] as MultiMeshInstance3D).multimesh.visible_instance_count = 0
	for color: int in per_color:
		var list: Array = per_color[color]
		var mmi := _chip_mmi(color)
		var mm := mmi.multimesh
		if mm.instance_count < list.size():
			mm.instance_count = maxi(list.size(), mm.instance_count * 2)
		for i in list.size():
			mm.set_instance_transform(i, list[i])
		mm.visible_instance_count = list.size()


func _chip_mmi(color: int) -> MultiMeshInstance3D:
	if _chip_mms.has(color):
		return _chip_mms[color]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = chip_mesh()
	mm.instance_count = 16
	mm.visible_instance_count = 0
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Chips%d" % color
	mmi.multimesh = mm
	mmi.material_override = chip_material(color)
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_chips_root.add_child(mmi)
	_chip_mms[color] = mmi
	return mmi


## Chips drawn on the felt right now (for tests).
func drawn_chip_count() -> int:
	var n := 0
	for color: int in _chip_mms:
		n += (_chip_mms[color] as MultiMeshInstance3D).multimesh.visible_instance_count
	return n


## The CASINO token's mesh with its UVs moved onto a chip texture of its own,
## so one mesh takes every seat colour.
static func chip_mesh() -> Mesh:
	if _chip_mesh != null:
		return _chip_mesh
	var scene := load(CHIP_MODEL) as PackedScene
	var source: Mesh = null
	if scene != null:
		var root := scene.instantiate()
		for node: Node in root.find_children("*", "MeshInstance3D", true, false):
			source = (node as MeshInstance3D).mesh
			break
		root.free()
	if source == null:
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.0297
		cyl.bottom_radius = 0.0297
		cyl.height = 0.0047
		cyl.radial_segments = 12
		_chip_mesh = cyl
		return _chip_mesh
	var arrays := source.surface_get_arrays(0)
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var lo := Vector2(INF, INF)
	var hi := -lo
	for u in uv:
		lo = lo.min(u)
		hi = hi.max(u)
	for i in uv.size():
		uv[i] = (uv[i] - lo) / (hi - lo).max(Vector2.ONE * 0.0001)
	arrays[Mesh.ARRAY_TEX_UV] = uv
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_chip_mesh = mesh
	return _chip_mesh


## One shared PSX material per seat colour: a chip face drawn in code (edge
## spots and an inner ring, like the CASINO tokens).
static func chip_material(color: int) -> Material:
	while _chip_mats.size() < COLORS.size():
		_chip_mats.append(_build_chip_material(COLORS[_chip_mats.size()]))
	return _chip_mats[posmod(color, COLORS.size())]


static func _build_chip_material(base: Color) -> Material:
	var size := 64
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := Vector2(size, size) * 0.5
	var white := Color(0.95, 0.94, 0.9)
	for y in size:
		for x in size:
			var d := Vector2(float(x) + 0.5, float(y) + 0.5) - c
			var r := d.length() / (float(size) * 0.5)
			var col := base
			if r > 0.74 and r <= 1.02:
				var ang := fposmod(atan2(d.y, d.x) + PI / 12.0, PI / 3.0)
				if ang < PI / 6.0:
					col = white
			elif r > 0.6 and r <= 0.66:
				col = white
			elif r <= 0.6:
				col = base.lightened(0.12)
			img.set_pixel(x, y, col)
	img.generate_mipmaps()
	var mat := ShaderMaterial.new()
	mat.shader = RetroStyle.get_surface_shader()
	mat.set_shader_parameter(&"albedo_color", Color.WHITE)
	mat.set_shader_parameter(&"albedo_texture", ImageTexture.create_from_image(img))
	mat.set_shader_parameter(&"uv_tiling", Vector2.ONE)
	mat.set_shader_parameter(&"emission_strength", 0.0)
	mat.set_shader_parameter(&"emission_color", Color.BLACK)
	mat.set_shader_parameter(&"ambient_floor", 0.3)
	return mat


# --------------------------------------------------------------------------
# Wheel build (every peer, once)
# --------------------------------------------------------------------------

## Splits the wheel model: the painted disc becomes a spinning rotor (and a
## static ball track) rebuilt on the sim's exact profile with the same
## texture, plus brass frets, deflector diamonds and the ball. The rim, base
## and turret are the model's own triangles.
func _build_wheel() -> void:
	if _wheel == null:
		return
	var source: MeshInstance3D = null
	for node: Node in _wheel.find_children("*", "MeshInstance3D", true, false):
		source = node as MeshInstance3D
		break
	if source == null or source.mesh == null:
		return
	var mat := source.get_active_material(0)
	var split := _split_wheel(source.mesh)
	var bowl := MeshInstance3D.new()
	bowl.name = "Bowl"
	bowl.mesh = _join([split[0], _profile_mesh(RouletteSim.STATOR.slice(0, 2), 64, 6, 0.0)], mat)
	_wheel.add_child(bowl)
	_rotor = Node3D.new()
	_rotor.name = "Rotor"
	_rotor.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_wheel.add_child(_rotor)
	var face := MeshInstance3D.new()
	face.name = "Face"
	face.mesh = _join([split[1], _profile_mesh(RouletteSim.ROTOR, RouletteSim.POCKETS * 2, 3,
		-0.5 * TAU / RouletteSim.POCKETS - RouletteSim.TEXTURE_TURN)], mat)
	_rotor.add_child(face)
	var brass := RetroStyle.material(Color(0.74, 0.6, 0.3), RetroStyle.TextureKind.FLAT)
	var frets := MeshInstance3D.new()
	frets.name = "Frets"
	frets.mesh = _fret_mesh()
	frets.material_override = brass
	frets.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_rotor.add_child(frets)
	var diamonds := MeshInstance3D.new()
	diamonds.name = "Diamonds"
	diamonds.mesh = _diamond_mesh()
	diamonds.material_override = brass
	diamonds.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_wheel.add_child(diamonds)
	_ball = MeshInstance3D.new()
	_ball.name = "Ball"
	var sphere := SphereMesh.new()
	sphere.radius = RouletteSim.BALL_RADIUS
	sphere.height = RouletteSim.BALL_RADIUS * 2.0
	sphere.radial_segments = 12
	sphere.rings = 6
	_ball.mesh = sphere
	_ball.material_override = RetroStyle.material(Color(0.97, 0.96, 0.92), RetroStyle.TextureKind.FLAT,
		Vector2.ONE, 0.12)
	_ball.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ball.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_ball.visible = false
	_wheel.add_child(_ball)
	for mi: MeshInstance3D in [bowl, face]:
		mi.layers = source.layers
	source.get_parent().remove_child(source)
	source.queue_free()


## [bowl arrays, turret arrays]: the model's triangles minus the painted
## disc (which the rebuilt surfaces replace). The turret spins with the rotor.
static func _split_wheel(mesh: Mesh) -> Array:
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var bowl := SurfaceTool.new()
	var turret := SurfaceTool.new()
	bowl.begin(Mesh.PRIMITIVE_TRIANGLES)
	turret.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tri_count := index.size() / 3 if not index.is_empty() else verts.size() / 3
	for t in tri_count:
		var ids := PackedInt32Array()
		for k in 3:
			ids.append(index[t * 3 + k] if not index.is_empty() else t * 3 + k)
		var centre := (verts[ids[0]] + verts[ids[1]] + verts[ids[2]]) / 3.0
		var r := Vector2(centre.x, centre.z).length()
		var painted := true
		for id in ids:
			var px := Vector2(uvs[id].x * 1720.0, uvs[id].y * 1080.0)
			painted = painted and px.x > 820.0 and px.x < 1140.0 and px.y > 180.0 and px.y < 490.0
		var target: SurfaceTool = null
		if r <= 0.08:
			target = turret
		elif painted and r < 0.531:
			continue
		else:
			target = bowl
		for id in ids:
			target.set_normal(normals[id])
			target.set_uv(uvs[id])
			target.add_vertex(verts[id])
	return [bowl.commit_to_arrays(), turret.commit_to_arrays()]


## A surface of revolution over [param line] ((radius, height) points), with
## [param segments] around (the first at [param start] radians) and
## [param splits] pieces per polyline segment, UV-mapped polar onto the wheel
## painting in Atlas 1 the same way the sim reads pockets.
static func _profile_mesh(line: Array[Vector2], segments: int, splits: int, start: float) -> Array:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for s in range(1, line.size()):
		var a := line[s - 1]
		var b := line[s]
		var along := b - a
		var n2 := Vector2(-along.y, along.x).normalized()
		if n2.y < 0.0:
			n2 = -n2
		for piece in splits:
			var p0 := a.lerp(b, float(piece) / float(splits))
			var p1 := a.lerp(b, float(piece + 1) / float(splits))
			for j in segments:
				var a0 := start + TAU * float(j) / float(segments)
				var a1 := start + TAU * float(j + 1) / float(segments)
				var quad: Array[Vector2] = [Vector2(p0.x, a0), Vector2(p1.x, a0), Vector2(p1.x, a1),
					Vector2(p0.x, a1)]
				var heights: Array[float] = [p0.y, p1.y, p1.y, p0.y]
				for k: int in [0, 1, 2, 0, 2, 3]:
					var r := quad[k].x
					var ang := quad[k].y
					var dir := RouletteSim.dir_of(ang)
					st.set_normal((dir * n2.x + Vector3.UP * n2.y).normalized())
					st.set_uv(_wheel_uv(r, ang))
					st.add_vertex(dir * r + Vector3.UP * heights[k])
	return st.commit_to_arrays()


## Atlas 1 UV of the wheel painting at radius [param r], model angle [param a].
static func _wheel_uv(r: float, a: float) -> Vector2:
	var tex_r := 72.4 + (r - 0.298) * 262.1
	var tex_a := a + RouletteSim.TEXTURE_TURN
	return Vector2((981.1 + tex_r * sin(tex_a)) / 1720.0, (335.8 - tex_r * cos(tex_a)) / 1080.0)


static func _join(parts: Array, mat: Material) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for arrays: Array in parts:
		if arrays.is_empty() or arrays[Mesh.ARRAY_VERTEX] == null \
				or (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).is_empty():
			continue
		st.append_from(_mesh_of(arrays), 0, Transform3D.IDENTITY)
	st.set_material(mat)
	var mesh := st.commit()
	if mesh.get_surface_count() > 0:
		mesh.surface_set_material(0, mat)
	return mesh


static func _mesh_of(arrays: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() > 0:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## 37 brass frets across the pocket trough, on the pocket edges (rotor frame).
static func _fret_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sector := TAU / RouletteSim.POCKETS
	var length := RouletteSim.POCKET_OUT - RouletteSim.POCKET_IN
	var height := RouletteSim.FRET_TOP - RouletteSim.POCKET_FLOOR
	var box := BoxMesh.new()
	box.size = Vector3(RouletteSim.FRET_HALF * 2.0, height, length)
	var box_arrays := box.get_mesh_arrays()
	var piece := _mesh_of(box_arrays)
	for k in RouletteSim.POCKETS:
		var a := (float(k) - 0.5) * sector - RouletteSim.TEXTURE_TURN
		var dir := RouletteSim.dir_of(a)
		var mid := dir * (RouletteSim.POCKET_IN + length * 0.5) \
			+ Vector3.UP * (RouletteSim.POCKET_FLOOR + height * 0.5)
		# Box local -Z along the radius.
		var basis := Basis.looking_at(dir, Vector3.UP)
		st.append_from(piece, 0, Transform3D(basis, mid))
	return st.commit()


## The track's 8 diamond deflectors (stretched octahedra) where the wheel
## painting shows them and the sim bumps the ball.
static func _diamond_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tips: Array[Vector3] = [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 1, 0), Vector3(0, -1, 0),
		Vector3(0, 0, 1), Vector3(0, 0, -1)]
	var faces := [[0, 2, 4], [2, 1, 4], [1, 3, 4], [3, 0, 4], [2, 0, 5], [1, 2, 5], [3, 1, 5], [0, 3, 5]]
	var scale := Vector3(RouletteSim.DIAMOND_HALF + RouletteSim.DIAMOND_BUMP,
		RouletteSim.DIAMOND_BUMP * 1.2, RouletteSim.DIAMOND_BUMP * 1.4)
	var y := RouletteSim.surface_height(RouletteSim.STATOR, RouletteSim.DIAMOND_R) + 0.002
	for k in 8:
		var radial := RouletteSim.dir_of(float(k) * PI / 4.0)
		var along := Vector3.UP.cross(radial)
		var basis := Basis(along, Vector3.UP, radial)
		var mid := radial * RouletteSim.DIAMOND_R + Vector3.UP * y
		for f: Array in faces:
			var p: Array[Vector3] = []
			for idx: int in f:
				p.append(mid + basis * (tips[idx] * scale))
			# Godot's front faces wind clockwise: the edge cross points inward.
			var out := (p[0] + p[1] + p[2]) / 3.0 - mid
			if (p[1] - p[0]).cross(p[2] - p[0]).dot(out) > 0.0:
				p.reverse()
			var n := -(p[1] - p[0]).cross(p[2] - p[0]).normalized()
			for v: Vector3 in p:
				st.set_normal(n)
				st.add_vertex(v)
	return st.commit()
