extends Node

## Autoload: GameState
##
## Shared, server-authoritative household state: the debt ladder, the day
## clock and the perks each paid bill unlocks. Cash is `$` in a
## player's inventory. Clients never write household fields directly.

signal money_changed(amount: int)
signal tier_changed(tier: int)
signal bill_paid(bill_index: int, tier: int)
signal bill_overdue(bill_index: int)
signal day_changed(day: int)
signal state_synced
signal bank_changed
## The session's [member difficulty] changed (the host's pick, a load, a sync).
signal difficulty_changed(level: int)

## One entry per bill. Paying entry N advances the player to tier N + 1.
## Rent is paid from the family bank first, then the payer's pocket cash
## (phone PAY RENT, see [method rent_funds]). `due_day` is the new-game
## deadline; each household keeps its own copy in [member bill_due_days].
const BILLS: Array[Dictionary] = [
	{"name": "Rent", "amount": 2500, "due_day": 6,
		"note": "The landlord wants $2500 by the end of day 6."},
]
## What each bill started at before `bill_bases` was saved (rent was $3500).
## Saves with `bill_bases` carry their own (rent was $3000 before $2500).
## An unpaid bill from such a save is rescaled to today's [constant BILLS]
## amount on load, overdue interest and all ([method _rebase_bills]).
const LEGACY_BILL_BASES: Array[int] = [3500]
## Rent's due day before it moved to 6. A save written before
## [member bill_due_days] was kept loads with this, so its deadline stays put.
const LEGACY_RENT_DUE_DAY := 3

## Cumulative perks granted at each tier. Index = tier.
const PERKS: Array[Dictionary] = [
	{"title": "Squatting", "move_speed": 1.00, "carry_slots": 20, "sell_bonus": 1.00,
		"blurb": "A floor and a bench."},
	{"title": "Tenant", "move_speed": 1.05, "carry_slots": 20, "sell_bonus": 1.05,
		"blurb": "Rent cleared. You walk a little faster."},
	{"title": "Connected", "move_speed": 1.08, "carry_slots": 20, "sell_bonus": 1.12,
		"blurb": "Power restored. Electronics recipes unlocked."},
	{"title": "Known", "move_speed": 1.12, "carry_slots": 20, "sell_bonus": 1.20,
		"blurb": "Dealers take your calls. Better prices."},
	{"title": "Trusted", "move_speed": 1.16, "carry_slots": 20, "sell_bonus": 1.30,
		"blurb": "Industrial salvage unlocked."},
	{"title": "Solvent", "move_speed": 1.20, "carry_slots": 20, "sell_bonus": 1.45,
		"blurb": "One bill left."},
	{"title": "Clear", "move_speed": 1.25, "carry_slots": 20, "sell_bonus": 1.60,
		"blurb": "Debt cleared."},
]

const DAY_LENGTH_SECONDS := 720.0
## Unpaid bills grow by this fraction of their value per day past the due date.
const OVERDUE_INTEREST := 0.12
const CASH_ID := &"dlloral"
const STARTING_CASH := 45
const ATM_WEEK_CAP := 10000
const DAYS_PER_WEEK := 7
## New household clock. 22:00 — first job is a night run.
const NEW_GAME_TIME := 22.0 / 24.0
## What the shared family bank holds on a clean save.
const STARTING_BANK := 2000
const HQ_PROPERTY := &"kastel_hq"

var money: int:
	get:
		return cash_count()
	set(value):
		_pending_cash = maxi(0, value)
var _pending_cash: int = 0
## Household bank. One shared BRANK account for the whole crew: every deposit,
## heist payout and planner order moves this number. Server-authoritative.
var bank: int = STARTING_BANK
## Household real estate ids. The starter rows (Kastel HQ and the crib,
## [method HeistCatalog.starter_properties]) are always owned; the rest are
## bought from the planner.
var owned_properties: Dictionary = {}
## Property id -> the name of the player who bought it (the plate by its
## door, [RealEstate]). Ids bought before this was kept have no entry.
var property_owners: Dictionary = {}
## Wall paint in owned places ([WallTint]): "<property id>|<room>" -> colour id.
var wall_tints: Dictionary = {}
var tier: int = 0
var bill_index: int = 0
var bill_amounts: Array[int] = []
## Due day per bill, set from [constant BILLS] on a new game and saved, so a
## later change to the catalog never moves a running household's deadline.
var bill_due_days: Array[int] = []
var day: int = 1
var time_of_day: float = NEW_GAME_TIME  # 0..1, new games start at night
var clock_running: bool = false
## What a death costs this session ([Difficulty.Level]). Host-owned: saved as
## `household.difficulty`, synced in [method _serialize]; an old save without
## it loads [constant Difficulty.DEFAULT]. A wipe keeps it.
var difficulty: int = Difficulty.DEFAULT
## Local: the level a brand-new save starts on (HOST SESSION / NEW SAVE pick,
## `--difficulty=`). [method SaveGame.on_host_started] applies it before a
## save file can override it.
var new_game_difficulty: int = Difficulty.NEW_GAME_DEFAULT

var _sync_accumulator := 0.0
## Host: seconds between clock packets when nothing else changed.
const CLOCK_SYNC_SECONDS := 2
var _clock_ticks := 0
## Host: [method _household_hash] of the last full push.
var _pushed_hash := 0
## Client: the host's clock is running ([method _rpc_clock]).
var _remote_clock_running := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	var cli := Difficulty.from_cmdline()
	if cli >= 0:
		new_game_difficulty = cli
	reset()
	# Net is registered after this autoload.
	_hook_net.call_deferred()


func _hook_net() -> void:
	if Net != null and not Net.peer_ready.is_connected(_on_peer_ready):
		Net.peer_ready.connect(_on_peer_ready)


## A late joiner gets the household at once (difficulty included), not on the
## next clock push.
func _on_peer_ready(peer_id: int) -> void:
	if not NetUtil.is_server(self) or peer_id <= 1 or multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc_id(peer_id, _net_payload())
	_rpc_clock.rpc_id(peer_id, day, time_of_day, clock_running)


func reset() -> void:
	_pending_cash = 0
	bank = STARTING_BANK
	owned_properties = {}
	_grant_starters()
	property_owners = {}
	wall_tints = {}
	tier = 0
	bill_index = 0
	day = 1
	time_of_day = NEW_GAME_TIME
	bill_amounts.clear()
	for bill: Dictionary in BILLS:
		bill_amounts.append(int(bill["amount"]))
	_reset_due_days()
	_emit_all()


func _reset_due_days() -> void:
	bill_due_days.clear()
	for bill: Dictionary in BILLS:
		bill_due_days.append(int(bill["due_day"]))


## Takes saved or synced due days when they fit [constant BILLS]; otherwise
## [param fallback] for every bill.
func _assign_due_days(saved: Variant, fallback: int) -> void:
	var rows: Array = (saved as Array).duplicate() if saved is Array else []
	bill_due_days.clear()
	if rows.size() == BILLS.size():
		for value: Variant in rows:
			bill_due_days.append(int(value))
		return
	for _bill: Dictionary in BILLS:
		bill_due_days.append(fallback)


func _process(delta: float) -> void:
	if not NetUtil.is_server(self):
		# Clients run the clock between the host's clock packets (the sun and
		# shadows used to step once a second with the 1 Hz state push). The
		# host alone turns the day.
		if _remote_clock_running:
			time_of_day = minf(time_of_day + delta / DAY_LENGTH_SECONDS, 0.999999)
		return
	if not clock_running:
		return

	time_of_day += delta / DAY_LENGTH_SECONDS
	while time_of_day >= 1.0:
		time_of_day -= 1.0
		_advance_day()

	_sync_accumulator += delta
	if _sync_accumulator >= 1.0:
		_sync_accumulator = 0.0
		_sync_tick()


## Host, once a second. The whole household used to go out here, reliable, to
## every client, only to keep the clock in step (and every client re-ran its
## real-estate, turf, quest and HUD refreshes on it). Now the household goes
## only when it changed (the mutators push at once; this catches a field
## written from outside), and the clock goes alone every
## [constant CLOCK_SYNC_SECONDS].
func _sync_tick() -> void:
	if multiplayer.multiplayer_peer == null:
		_push_state()
		return
	if _household_hash() != _pushed_hash:
		_push_state()
		return
	_clock_ticks += 1
	if _clock_ticks >= CLOCK_SYNC_SECONDS:
		_clock_ticks = 0
		_rpc_clock.rpc(day, time_of_day, clock_running)


## Everything [method _serialize] sends except the clock.
func _household_hash() -> int:
	var state := _net_payload()
	state.erase("day")
	state.erase("time_of_day")
	return state.hash()


## [method _serialize] without the save-only fields.
func _net_payload() -> Dictionary:
	var state := _serialize()
	state.erase("money")
	state.erase("bill_bases")
	return state


@rpc("authority", "call_remote", "unreliable_ordered")
func _rpc_clock(new_day: int, time: float, running: bool) -> void:
	_remote_clock_running = running
	time_of_day = clampf(time, 0.0, 0.999999)
	if new_day != day:
		day = new_day
		day_changed.emit(day)


# --------------------------------------------------------------------------
# Queries
# --------------------------------------------------------------------------

## Host / solo: set the session's difficulty, tell every peer (a toast) and
## save soon. False on a client (only the host decides) or when unchanged.
func server_set_difficulty(level: int) -> bool:
	if not NetUtil.is_server(self):
		return false
	level = Difficulty.clamp_level(level)
	if level == difficulty:
		return false
	if multiplayer.multiplayer_peer == null:
		_rpc_difficulty(level)
	else:
		_rpc_difficulty.rpc(level)
	if SaveGame != null:
		SaveGame.save_soon()
	return true


## Every peer: the host changed the difficulty mid-session.
@rpc("authority", "call_local", "reliable")
func _rpc_difficulty(level: int) -> void:
	_set_difficulty(level)
	UIManager.toast("Difficulty set to %s." % Difficulty.name_of(difficulty), UIManager.ToastKind.INFO, 2.4)


func _set_difficulty(level: int) -> void:
	level = Difficulty.clamp_level(level)
	if level == difficulty:
		return
	difficulty = level
	difficulty_changed.emit(difficulty)


func current_bill() -> Dictionary:
	if bill_index >= BILLS.size():
		return {}
	var bill: Dictionary = BILLS[bill_index].duplicate()
	bill["amount"] = bill_amounts[bill_index]
	if bill_index < bill_due_days.size():
		bill["due_day"] = bill_due_days[bill_index]
	bill["index"] = bill_index
	return bill


func current_bill_amount() -> int:
	if bill_index >= bill_amounts.size():
		return 0
	return bill_amounts[bill_index]


func perks() -> Dictionary:
	return PERKS[clampi(tier, 0, PERKS.size() - 1)]


func move_speed_multiplier() -> float:
	return float(perks()["move_speed"])


func carry_slots() -> int:
	return int(perks()["carry_slots"])


func sell_multiplier() -> float:
	return float(perks()["sell_bonus"])


func is_debt_cleared() -> bool:
	return bill_index >= BILLS.size()


## 24h label for the phone clock.
func clock_string() -> String:
	var total_minutes := int(time_of_day * 1440.0)
	return "%02d:%02d" % [total_minutes / 60, total_minutes % 60]


func clock_hour() -> int:
	return int(time_of_day * 1440.0) / 60


func skip_to_hour(hour: int) -> void:
	if not NetUtil.is_server(self):
		return
	var target := clampf(float(posmod(hour, 24)) / 24.0, 0.0, 0.999999)
	if time_of_day >= target:
		_advance_day()
	time_of_day = target
	_push_state()
	state_synced.emit()


func hour_in_window(hour: int, from_hour: int, until_hour: int) -> bool:
	hour = posmod(hour, 24)
	from_hour = posmod(from_hour, 24)
	until_hour = posmod(until_hour, 24)
	if from_hour == until_hour:
		return true
	if from_hour < until_hour:
		return hour >= from_hour and hour < until_hour
	return hour >= from_hour or hour < until_hour


func format_money(amount: int) -> String:
	return "-$%d" % -amount if amount < 0 else "$%d" % amount


func is_cash(id: StringName) -> bool:
	return id == CASH_ID


func cash_count(player: Player = null) -> int:
	var bag := _cash_inventory(player)
	if bag == null:
		return 0
	return bag.count_of(CASH_ID)


func grant_pending_cash(player: Player) -> void:
	if not NetUtil.is_server(self) or player == null or player.inventory == null:
		return
	if _pending_cash <= 0:
		return
	if player.inventory.count_of(CASH_ID) > 0:
		_pending_cash = 0
		return
	# Through add_money: a bag with no cell for it drops the cash at their feet.
	var pending := _pending_cash
	_pending_cash = 0
	add_money(pending, player, false)


# --------------------------------------------------------------------------
# Server-side mutations
# --------------------------------------------------------------------------

## [param earned] false for money that only moves (bank withdrawals,
## refunds, F3 cheats): it stays off the lifetime earnings ([method note_earned]).
func add_money(amount: int, player: Player = null, earned: bool = true) -> void:
	if not NetUtil.is_server(self) or amount <= 0:
		return
	var bag := _cash_inventory(player)
	if bag == null:
		return
	if earned:
		note_earned(amount)
	var leftover := bag.add(CASH_ID, amount)
	if leftover > 0:
		var owner := player if player != null and is_instance_valid(player) else _cash_player()
		if owner != null and WorldRuntime.current != null:
			WorldRuntime.drop_for(owner, CASH_ID, leftover, owner.global_position + Vector3.UP)
	_emit_money()


func try_spend(amount: int, player: Player = null) -> bool:
	if not NetUtil.is_server(self):
		return false
	if amount <= 0:
		return true
	var bag := _cash_inventory(player)
	if bag == null or bag.count_of(CASH_ID) < amount:
		return false
	if not bag.remove(CASH_ID, amount):
		return false
	_emit_money()
	return true


func week_index() -> int:
	return int((maxi(day, 1) - 1) / DAYS_PER_WEEK)


## Day changes until [method week_index] moves on (the ATM's weekly deposit
## limit resets): 7 on a week's first day, 1 on its last.
func days_to_next_week() -> int:
	return DAYS_PER_WEEK - (maxi(day, 1) - 1) % DAYS_PER_WEEK


## Days elapsed as a float. `1.0` is one full in-game day (24 hours).
func clock() -> float:
	return float(maxi(day, 1) - 1) + clampf(time_of_day, 0.0, 0.999999)


func _sync_atm_week(player: Player) -> void:
	if player == null:
		return
	var week := week_index()
	if player.atm_week_index != week:
		player.atm_week_index = week
		player.atm_week_deposited = 0


func atm_week_remaining(player: Player) -> int:
	if player == null:
		return 0
	_sync_atm_week(player)
	return maxi(0, ATM_WEEK_CAP - player.atm_week_deposited)


## Shared crew balance. Same number on every peer.
func bank_balance() -> int:
	return maxi(0, bank)


## Server-only. Heist payouts, mission rewards, anything that credits the crew.
## [param earned] as in [method add_money].
func bank_add(amount: int, earned: bool = true) -> void:
	if not NetUtil.is_server(self) or amount <= 0:
		return
	if earned:
		note_earned(amount)
	bank = maxi(0, bank) + amount
	bank_changed.emit()
	_push_state()


## Server-only. Planner orders and real estate pull straight from the crew account.
func owns_property(id: StringName) -> bool:
	if id == &"":
		return true
	return bool(owned_properties.get(String(id), false))


func grant_property(id: StringName) -> void:
	if not NetUtil.is_server(self) or id == &"":
		return
	owned_properties[String(id)] = true
	state_synced.emit()
	_push_state()


## Planner BUY. Server-authoritative. Returns "" on success, else a toast.
## [param buyer] (a peer id) names the owner on the door plate.
func try_buy_property(id: StringName, buyer: int = 0) -> String:
	if not NetUtil.is_server(self):
		return "Offline."
	if owns_property(id):
		return "Already owned."
	var row := HeistCatalog.property(id)
	if row.is_empty():
		return "Not in this city." if not HeistCatalog.catalog_property(id).is_empty() else "Unknown property."
	if not RealEstate.on_map(id):
		return "Not in this city."
	if bool(row.get("coming_soon", false)):
		return "Not for sale yet."
	var blocked := RealEstate.purchase_blocker(id)
	if not blocked.is_empty():
		return blocked
	var price := int(row.get("price", 0))
	if price > 0 and not bank_try_spend(price):
		return "Need %s in the family bank." % format_money(price)
	owned_properties[String(id)] = true
	if buyer > 0 and Net != null:
		property_owners[String(id)] = Net.peer_name(buyer)
	bank_changed.emit()
	state_synced.emit()
	_push_state()
	RealEstate.announce_purchase(id)
	return ""


func request_buy_property(id: StringName) -> void:
	if NetUtil.is_server(self):
		var why := try_buy_property(id, Net.local_id() if Net != null else 1)
		if not why.is_empty():
			_notify_rejected(why)
		return
	if multiplayer.multiplayer_peer != null:
		_rpc_buy_property.rpc_id(1, id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_buy_property(id: StringName) -> void:
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	var why := try_buy_property(id, peer)
	if not why.is_empty():
		if peer > 0:
			_notify_rejected_remote.rpc_id(peer, why)
		else:
			_notify_rejected(why)


## Planner SELL. Server-authoritative. Returns "" on success, else a toast.
## The family bank gets [method HeistCatalog.resale_price] plus what
## everything left inside fetches ([method RealEstate.server_clear_for_sale]);
## ownership, the door plate name and the wall paint go, and every peer's
## city follows ([method RealEstate.apply_now] on the push). [param seller]
## (a peer id) gets the cables back, the way taking a piece down does.
func try_sell_property(id: StringName, seller: int = 0) -> String:
	if not NetUtil.is_server(self):
		return "Offline."
	var blocked := RealEstate.sale_blocker(id)
	if not blocked.is_empty():
		return blocked
	var refund := HeistCatalog.resale_price(id)
	var contents := RealEstate.server_clear_for_sale(id, seller)
	owned_properties.erase(String(id))
	property_owners.erase(String(id))
	var prefix := String(id) + "|"
	for key: Variant in wall_tints.keys():
		if String(key).begins_with(prefix):
			wall_tints.erase(key)
	var total := refund + int(contents.get("value", 0))
	# A sale is the crew's own money coming back, not new earnings.
	bank = maxi(0, bank) + total
	bank_changed.emit()
	state_synced.emit()
	_push_state()
	RealEstate.announce_sale(id, total, int(contents.get("count", 0)))
	return ""


func request_sell_property(id: StringName) -> void:
	if NetUtil.is_server(self):
		var why := try_sell_property(id, Net.local_id() if Net != null else 1)
		if not why.is_empty():
			_notify_rejected(why)
		return
	if multiplayer.multiplayer_peer != null:
		_rpc_sell_property.rpc_id(1, id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_sell_property(id: StringName) -> void:
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	var why := try_sell_property(id, peer)
	if not why.is_empty():
		if peer > 0:
			_notify_rejected_remote.rpc_id(peer, why)
		else:
			_notify_rejected(why)


## Server-only. New money for the household (pay, sales, loot cashed in):
## every connected player's lifetime earnings ([Achievements]).
func note_earned(amount: int) -> void:
	if NetUtil.is_server(self) and amount > 0 and Achievements != null:
		Achievements.server_count_all(Achievements.STAT_EARNED, amount)


func bank_try_spend(amount: int) -> bool:
	if not NetUtil.is_server(self):
		return false
	if amount <= 0:
		return true
	if bank < amount:
		return false
	bank -= amount
	bank_changed.emit()
	_push_state()
	return true


# --------------------------------------------------------------------------
# Paying a seller: pocket cash first, the rest by card where they take one
# ([CardSellers]). The split reads the same on every peer; only the host pays.
# --------------------------------------------------------------------------

## What [param player] can spend at [param seller]: pocket cash, plus the
## family bank when the seller takes a card.
func funds_for(seller: StringName, player: Player = null) -> int:
	var cash := cash_count(player)
	return cash + bank_balance() if CardSellers.takes_card(seller) else cash


## How [param amount] splits at [param seller]: {"cash", "card", "ok"}. Pocket
## cash goes first; "card" is the rest, drawn from the family bank. "ok" is
## false when the pocket (plus the bank at a card seller) can't cover it.
func pay_split(amount: int, seller: StringName, player: Player = null) -> Dictionary:
	var total := maxi(amount, 0)
	var cash := mini(cash_count(player), total)
	var card := total - cash
	var ok := card == 0 or (CardSellers.takes_card(seller) and card <= bank_balance())
	return {"cash": cash, "card": card, "ok": ok}


## Server: [param player] pays [param amount] to [param seller], all or nothing
## (cash first, the rest from the family bank at a card seller).
func try_pay(amount: int, seller: StringName, player: Player = null) -> bool:
	if not NetUtil.is_server(self):
		return false
	if amount <= 0:
		return true
	var split := pay_split(amount, seller, player)
	if not bool(split["ok"]):
		return false
	var cash := int(split["cash"])
	if cash > 0 and not try_spend(cash, player):
		return false
	if not bank_try_spend(int(split["card"])):
		add_money(cash, player, false)
		return false
	return true


## Server: hand back [param amount] of a payment that split as [param split]
## ([method pay_split]): the card part goes back to the bank first, the rest
## to the pocket.
func refund_pay(amount: int, split: Dictionary, player: Player = null) -> void:
	if not NetUtil.is_server(self) or amount <= 0:
		return
	var to_bank := mini(amount, int(split.get("card", 0)))
	bank_add(to_bank, false)
	add_money(amount - to_bank, player, false)


## Why [param amount] can't be paid at [param seller]: "Cash only." when the
## pocket is short at a cash-only seller but the bank would have covered it,
## else "Not enough $. Need <amount>.".
func pay_refusal(amount: int, seller: StringName, player: Player = null) -> String:
	if cash_only_short(amount, seller, player):
		return "Cash only."
	return "Not enough $. Need %s." % format_money(amount)


## True when [param seller] is cash only and the pocket is short of
## [param amount] but the family bank would have covered the rest.
func cash_only_short(amount: int, seller: StringName, player: Player = null) -> bool:
	var cash := cash_count(player)
	return not CardSellers.takes_card(seller) and cash < amount and cash + bank_balance() >= amount


## The split line a checkout shows: "$12 cash + $88 card", "$88 card", or ""
## when the pocket covers it all (or it can't be paid).
func pay_split_text(amount: int, seller: StringName, player: Player = null) -> String:
	var split := pay_split(amount, seller, player)
	var card := int(split["card"])
	if card <= 0 or not bool(split["ok"]):
		return ""
	var cash := int(split["cash"])
	if cash <= 0:
		return "%s card" % format_money(card)
	return "%s cash + %s card" % [format_money(cash), format_money(card)]


func deposit_to_bank(player: Player, amount: int) -> int:
	if not NetUtil.is_server(self) or player == null or amount <= 0:
		return 0
	_sync_atm_week(player)
	var take := mini(amount, mini(cash_count(player), atm_week_remaining(player)))
	if take <= 0:
		return 0
	if not try_spend(take, player):
		return 0
	bank += take
	player.atm_week_deposited += take
	player.sync_bank()
	bank_changed.emit()
	_push_state()
	return take


func withdraw_from_bank(player: Player, amount: int) -> int:
	if not NetUtil.is_server(self) or player == null or amount <= 0:
		return 0
	var take := mini(amount, maxi(0, bank))
	# Only what the bag has room for leaves the bank (a full bag used to get
	# the bills dropped at the player's feet).
	if player.inventory != null:
		take = mini(take, player.inventory.space_for(CASH_ID, take))
	if take <= 0:
		return 0
	bank -= take
	add_money(take, player, false)
	player.sync_bank()
	bank_changed.emit()
	_push_state()
	return take


func try_pay_bill(player: Player, quiet: bool = false) -> bool:
	if not NetUtil.is_server(self):
		return false
	if not _pay_current_bill_server(player):
		if not quiet:
			_notify_rejected("Not enough $.")
		return false
	return true


func _cash_inventory(player: Player = null) -> Inventory:
	var p := player
	if p == null or not is_instance_valid(p):
		p = UIManager.local_player as Player if UIManager != null else null
	if p == null:
		p = NetUtil.player_for_peer(NetUtil.SERVER_ID)
	if p == null or p.inventory == null:
		return null
	return p.inventory


func _payer_for_peer(peer: int) -> Player:
	var found := NetUtil.player_for_peer(peer)
	if found != null:
		return found
	# A client with no body yet (rejoining, in the creator) pays nothing: the
	# fallback below is the host's own pocket, for the host's own request.
	if peer > NetUtil.SERVER_ID:
		return null
	return _cash_player()


func _emit_money() -> void:
	money_changed.emit(cash_count())


func _advance_day() -> void:
	day += 1
	var bill := current_bill()
	if not bill.is_empty() and day > int(bill["due_day"]):
		var extra := int(round(float(bill_amounts[bill_index]) * OVERDUE_INTEREST))
		bill_amounts[bill_index] += extra
		_notify_overdue.rpc(bill_index)
	_notify_day.rpc(day)
	_push_state()


## Bank plus [param player]'s pocket cash: what PAY RENT can draw on.
func rent_funds(player: Player = null) -> int:
	return bank_balance() + cash_count(player)


func _pay_current_bill_server(player: Player) -> bool:
	if is_debt_cleared():
		return false
	var cost := bill_amounts[bill_index]
	if rent_funds(player) < cost:
		return false
	var from_bank := mini(bank_balance(), cost)
	if cost > from_bank and not try_spend(cost - from_bank, player):
		return false
	if from_bank > 0:
		bank = bank_balance() - from_bank
		bank_changed.emit()
	var paid_index := bill_index
	bill_index += 1
	tier = mini(bill_index, PERKS.size() - 1)
	_notify_bill_paid.rpc(paid_index, tier)
	_push_state()
	return true


# --------------------------------------------------------------------------
# Client requests
# --------------------------------------------------------------------------

func request_pay_bill() -> void:
	if NetUtil.is_server(self):
		try_pay_bill(_cash_player())
	else:
		_rpc_request_pay_bill.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_pay_bill() -> void:
	if not NetUtil.is_server(self):
		return
	var sender := multiplayer.get_remote_sender_id()
	var payer := _payer_for_peer(sender)
	if payer == null:
		return
	if not _pay_current_bill_server(payer):
		_notify_rejected_remote.rpc_id(sender, "Not enough $.")


func _cash_player() -> Player:
	var bag_owner := UIManager.local_player as Player if UIManager != null else null
	if bag_owner != null:
		return bag_owner
	return NetUtil.player_for_peer(NetUtil.SERVER_ID)


# --------------------------------------------------------------------------
# Replication
# --------------------------------------------------------------------------

func _push_state() -> void:
	if not NetUtil.is_server(self):
		return
	if multiplayer.multiplayer_peer == null:
		state_synced.emit()
		return
	_pushed_hash = _household_hash()
	_clock_ticks = 0
	_apply_state.rpc(_net_payload())
	_rpc_clock.rpc(day, time_of_day, clock_running)


func _serialize() -> Dictionary:
	return {
		"money": 0,
		"bank": bank,
		"owned": owned_properties.duplicate(),
		"owners": property_owners.duplicate(),
		"wall_tints": wall_tints.duplicate(),
		"tier": tier,
		"bill_index": bill_index,
		"bill_amounts": bill_amounts,
		"bill_bases": BILLS.map(func(b: Dictionary) -> int: return int(b["amount"])),
		"bill_due_days": bill_due_days.duplicate(),
		"day": day,
		"time_of_day": time_of_day,
		"difficulty": Difficulty.id_of(difficulty),
	}


@rpc("authority", "call_remote", "reliable")
func _apply_state(data: Dictionary) -> void:
	var old_tier := tier
	var old_bank := bank
	bank = maxi(0, int(data.get("bank", bank)))
	_apply_owned(data.get("owned", {}))
	_apply_owners(data.get("owners", {}))
	_apply_wall_tints(data.get("wall_tints", {}))
	tier = int(data.get("tier", tier))
	bill_index = int(data.get("bill_index", bill_index))
	var amounts: Array = data.get("bill_amounts", bill_amounts)
	bill_amounts.assign(amounts)
	if data.has("bill_due_days"):
		_assign_due_days(data["bill_due_days"], int(BILLS[0]["due_day"]))
	var old_day := day
	day = int(data.get("day", day))
	time_of_day = float(data.get("time_of_day", time_of_day))
	if data.has("difficulty"):
		_set_difficulty(Difficulty.from_id(data["difficulty"], difficulty))

	if tier != old_tier:
		tier_changed.emit(tier)
	if day != old_day:
		day_changed.emit(day)
	if bank != old_bank:
		bank_changed.emit()
	state_synced.emit()


@rpc("authority", "call_local", "reliable")
func _notify_bill_paid(index: int, new_tier: int) -> void:
	tier = new_tier
	bill_paid.emit(index, new_tier)
	tier_changed.emit(new_tier)
	_emit_money()


@rpc("authority", "call_local", "reliable")
func _notify_overdue(index: int) -> void:
	bill_overdue.emit(index)


@rpc("authority", "call_local", "reliable")
func _notify_day(new_day: int) -> void:
	day = new_day
	day_changed.emit(new_day)


@rpc("authority", "call_remote", "reliable")
func _notify_rejected_remote(reason: String) -> void:
	_notify_rejected(reason)


func _notify_rejected(reason: String) -> void:
	if UIManager != null:
		UIManager.toast(reason, UIManager.ToastKind.ERROR)


func _apply_owned(raw: Variant) -> void:
	owned_properties.clear()
	if typeof(raw) == TYPE_DICTIONARY:
		for key: Variant in raw:
			if bool((raw as Dictionary).get(key, false)):
				owned_properties[String(key)] = true
	_grant_starters()


## Kastel HQ and the crib are the household's from day one, so an old save
## from before a starter row existed comes back owning it too.
func _grant_starters() -> void:
	owned_properties[String(HQ_PROPERTY)] = true
	for id: StringName in HeistCatalog.starter_properties():
		owned_properties[String(id)] = true


func _apply_owners(raw: Variant) -> void:
	property_owners.clear()
	if typeof(raw) != TYPE_DICTIONARY:
		return
	for key: Variant in raw:
		var who := str((raw as Dictionary)[key]).strip_edges()
		if not who.is_empty():
			property_owners[String(key)] = who


func _apply_wall_tints(raw: Variant) -> void:
	wall_tints.clear()
	if typeof(raw) != TYPE_DICTIONARY:
		return
	for key: Variant in raw:
		var colour := StringName(str((raw as Dictionary)[key]))
		if String(key).contains("|") and colour != WallTint.ORIGINAL and WallTint.is_colour(colour):
			wall_tints[String(key)] = String(colour)


## Server: paint the room [param key] ("<property id>|<room>") [param colour]
## ([constant WallTint.ORIGINAL] takes the paint off). Callers check the rules
## ([method BuildController.server_paint]).
func set_wall_tint(key: String, colour: StringName) -> void:
	if not NetUtil.is_server(self):
		return
	if colour == WallTint.ORIGINAL or colour == &"":
		wall_tints.erase(key)
	else:
		wall_tints[key] = String(colour)
	state_synced.emit()
	_push_state()


func wall_tint(key: String) -> StringName:
	return StringName(wall_tints.get(key, ""))


## The name on [param id]'s door plate: whoever bought it, else the host.
func property_owner(id: StringName) -> String:
	var who := String(property_owners.get(String(id), ""))
	if who.is_empty() and Net != null:
		who = Net.peer_name(1)
	return who


func _emit_all() -> void:
	_emit_money()
	tier_changed.emit(tier)
	day_changed.emit(day)
	bank_changed.emit()
	state_synced.emit()


# --------------------------------------------------------------------------
# Save / load payload (used by the host)
# --------------------------------------------------------------------------

func to_save_dict() -> Dictionary:
	return _serialize()


## Unpaid bills saved against an older [constant BILLS] amount keep their
## share of it: rent saved at $3500 (or $3920 a day late) loads at $2500
## ($2800), and so does rent saved at $3000 ($3360 late). Paid bills are
## history and stay as they are.
func _rebase_bills(saved: Variant) -> void:
	var bases: Array = saved if typeof(saved) == TYPE_ARRAY else LEGACY_BILL_BASES
	for i in range(bill_index, mini(bill_amounts.size(), bases.size())):
		var was := int(bases[i])
		var now := int(BILLS[i]["amount"])
		if was > 0 and was != now:
			bill_amounts[i] = int(round(float(bill_amounts[i]) * now / was))


func from_save_dict(data: Dictionary) -> void:
	_pending_cash = int(data.get("money", 0))
	bank = maxi(0, int(data.get("bank", STARTING_BANK)))
	_apply_owned(data.get("owned", {}))
	_apply_owners(data.get("owners", {}))
	_apply_wall_tints(data.get("wall_tints", {}))
	tier = int(data.get("tier", tier))
	bill_index = int(data.get("bill_index", bill_index))
	bill_amounts.clear()
	for amount: Variant in data.get("bill_amounts", []):
		bill_amounts.append(int(amount))
	if bill_amounts.is_empty() or bill_amounts.size() != BILLS.size():
		bill_amounts.clear()
		for bill: Dictionary in BILLS:
			bill_amounts.append(int(bill["amount"]))
		bill_index = clampi(bill_index, 0, BILLS.size())
	else:
		_rebase_bills(data.get("bill_bases", LEGACY_BILL_BASES))
	# Saves from before due days were kept had rent on day 3: keep it there.
	_assign_due_days(data.get("bill_due_days", null), LEGACY_RENT_DUE_DAY)
	day = int(data.get("day", day))
	time_of_day = float(data.get("time_of_day", time_of_day))
	# Saves from before the setting load on the default (what deaths cost then).
	_set_difficulty(Difficulty.from_id(data.get("difficulty", ""), Difficulty.DEFAULT))
	_emit_all()
