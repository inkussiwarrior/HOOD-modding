class_name CarDealerNpc
extends Npc

## The car salesman ([CarDealerCatalog]): a shopkeeper (archetype
## `car_vendor`, [DialogueBank]) whose "Look at the cars" opens the catalog
## window ([CarDealerWindow]) on the talker's screen. BUY asks the host
## ([method request_buy]): it checks the buyer is at the desk, the car is on
## sale, the lot out front is clear ([method CarDealerCatalog.spot_clear]) and
## the money (pocket cash first, the rest by card: [method GameState.try_pay]),
## then parks the car on the delivery marker, owned by the household
## ([member Vehicle.net_owned]), unlocked and saved.

## Window id of the catalog.
const WINDOW := &"car_dealer"
## The buyer must stand this close to the salesman for a sale (m).
const REACH := 6.0
## Said over the desk when a sale goes through.
const SOLD_LINE := "Pleasure. Drive it like you paid for it."

## Host: a sale went through ([param car] parked out front).
signal car_sold(car: Vehicle, peer: int)


func _handle_option(option_id: StringName, peer: int) -> void:
	if option_id == &"browse_cars":
		var player := NetUtil.player_for_peer(peer)
		if player != null and not is_dead():
			_open_catalog_for(player)
		return
	super._handle_option(option_id, peer)


func _open_catalog_for(player: Player) -> void:
	if player.is_local:
		_open_catalog_ui()
	else:
		_rpc_open_catalog.rpc_id(player.peer_id)


@rpc("authority", "call_remote", "reliable")
func _rpc_open_catalog() -> void:
	_open_catalog_ui()


func _open_catalog_ui() -> void:
	var window := UIManager.find_window(WINDOW)
	if window == null:
		return
	window.call(&"bind_vendor", self)
	UIManager.open(WINDOW)


## A sale ends the visit: the catalog shuts with the talk.
func _shut_visit_windows() -> void:
	super._shut_visit_windows()
	var window := UIManager.find_window(WINDOW)
	if window != null and window.is_open and window.call(&"vendor") == self:
		window.close()


# --------------------------------------------------------------------------
# Buying
# --------------------------------------------------------------------------

## Buyer: BUY on [param car_id] ([constant CarDealerCatalog.ROWS]).
func request_buy(car_id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_buy(_local_peer(), car_id)
	else:
		_rpc_buy_car.rpc_id(1, car_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_buy_car(car_id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_buy(multiplayer.get_remote_sender_id(), car_id)


## Host: the sale. Returns the parked car, or null when refused (the buyer
## hears why).
func _server_buy(peer: int, car_id: StringName) -> Vehicle:
	var player := NetUtil.player_for_peer(peer)
	if player == null or player.is_dead():
		return null
	if is_dead() or is_vacant() or player.global_position.distance_to(global_position) > REACH:
		_answer(peer, false, "Come back to the desk if you want a car.")
		return null
	var entry := CarDealerCatalog.row(car_id)
	if entry.is_empty():
		return null
	var spot := CarDealerCatalog.delivery_for(self)
	if spot == null:
		_answer(peer, false, "Lot's closed. Nowhere to park it.")
		return null
	if not CarDealerCatalog.spot_clear(spot):
		_answer(peer, false, "Something's parked on the lot out front. Clear it and I'll bring it round.")
		return null
	var cost := int(entry["price"])
	if not GameState.try_pay(cost, CarDealerCatalog.SELLER, player):
		_answer(peer, false, GameState.pay_refusal(cost, CarDealerCatalog.SELLER, player))
		return null
	var car := CarDealerCatalog.deliver(car_id, spot, SaveGame.account_id_for(peer), player.display_name)
	if car == null:
		# The world would not take the car: the money goes back in the pocket.
		GameState.add_money(cost, player)
		_answer(peer, false, "Paperwork jammed. Try again in a minute.")
		return null
	# On disk now, with the money it took (see CarMods._server_buy).
	SaveGame.save_soon()
	_purchase_fx.rpc(peer)
	_say.rpc(SOLD_LINE)
	_answer(peer, true, "Your new ride is out front. Keys are in it.")
	car_sold.emit(car, peer)
	server_end_shop_visit(peer)
	return car


## Host: tells [param peer] how the sale went (a toast, and the window
## unlocks BUY again).
func _answer(peer: int, ok: bool, text: String) -> void:
	if peer == _local_peer():
		_show_answer(ok, text)
	elif NetUtil.can_see(self, peer):
		_rpc_answer.rpc_id(peer, ok, text)


@rpc("authority", "call_remote", "reliable")
func _rpc_answer(ok: bool, text: String) -> void:
	_show_answer(ok, text)


func _show_answer(ok: bool, text: String) -> void:
	UIManager.toast(text, UIManager.ToastKind.GOOD if ok else UIManager.ToastKind.WARN, 2.6)
	var window := UIManager.find_window(WINDOW)
	if window != null and window.has_method(&"sale_answered"):
		window.call(&"sale_answered", ok)
