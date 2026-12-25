class_name StoreBuildController
extends Node

## Build mode, the same everywhere the crew may build: owned flats and
## garages, Kastel HQ's build zone (any [ApartmentZone] that lets this player
## build) and shops the crew owns (Customize store). B opens it (F too in an
## owned shop). The full-height side panel on the left ([StoreBuildPanel])
## opens with the mouse free. Clicking a piece slides the panel away, the mouse
## goes back to aiming and a see-through ghost follows the crosshair while the
## player walks. The basket and PURCHASE sit on the HUD, the keys are HUD hints.
##
## Panel tabs:
##   INVENTORY  paid kits in the bag (and the kit box in the hands). LMB places
##              one straight away through [BuildController] (server re-check,
##              [method Inventory.remove_paid], [method WorldRuntime.spawn_placed]).
##   SHOP       pieces you don't own. LMB drops a white ghost in the basket;
##              PURCHASE buys and places the whole basket. Homes sell the
##              furniture store's catalog ([FurnitureCatalog], its prices) from
##              the player's cash ([method BuildController.request_buy_place]);
##              owned shops sell [constant StoreCatalog.FITOUT] from the family
##              bank ([method Stores.request_fitout]).
##   DESTROY    [BuildController] destroy mode (X while build mode is open).
##              The only way into it; refunds as before.
##   PAINT      owned flats, buildings and garages only ([WallTint]): pick a
##              colour, the aimed room's walls preview it, LMB paints it
##              ([method BuildController.request_paint]).
##
##   LMB    place (bag) / add to the basket (shop) / take down (destroy)
##   RMB    aiming with nothing picked: move the placed piece under the
##          crosshair (it turns into the ghost, LMB puts it down, RMB again
##          puts it back; [method BuildController.begin_move]). Else take a
##          basket piece back out; in a shop also mark a placed fit-out piece
##          for removal (half its price comes back). Panel open: under the
##          mouse.
##   Wheel  rotate the ghost (R too)
##   B      bring the panel and the mouse back / tuck them away again
##   F/Esc  leave (the basket is dropped)
##
## Local only: one per player, only the local player's runs.

signal changed

const REACH := 7.0
## The mouse ray starts at the camera, a little further back than the aim.
const MOUSE_REACH := 10.0
const PLACE_MASK := 1 | 16
const PICK_MASK := 1 | 16
const ROTATE_STEP := deg_to_rad(15.0)
const REMOVE_FADE := 0.65

## Where build mode runs: a shop the crew owns, or a home build zone.
const SITE_SHOP := &"shop"
const SITE_HOME := &"home"
## Panel tabs.
const SECTION_BAG := &"inventory"
const SECTION_SHOP := &"shop"
const SECTION_DESTROY := &"destroy"
const SECTION_PAINT := &"paint"
const SECTIONS: Array[Array] = [
	[SECTION_BAG, "INVENTORY"], [SECTION_SHOP, "SHOP"], [SECTION_DESTROY, "DESTROY"],
	[SECTION_PAINT, "PAINT"],  # MSGCTXT: wall paint
]
## PAINT is wall paint, not the car shop's paint job.
const PAINT_CONTEXT := &"wall paint"

var active := false
var site: StringName = &""
## The owned shop being fitted out (empty at home).
var business: StringName = &""
var section: StringName = SECTION_SHOP
## SHOP sub-tab: a [constant StoreCatalog.FITOUT_TABS] id in shops, a
## [constant FurnitureCatalog.TABS] id at home.
var tab: StringName = &"shelves"
var selected: StringName = &""
## Where [member selected] comes from: [constant SECTION_BAG] or [constant SECTION_SHOP].
var source: StringName = &""
## Basket pieces: {item: StringName, xform: Transform3D, node: Node3D}.
var pending: Array[Dictionary] = []
## Placed pieces marked for removal on PURCHASE (shops).
var removals: Array[Node3D] = []
## Why the ghost cannot go where it is ("" when it can).
var why := ""

var _player: Player
var _ghost: Node3D
var _ghost_item: StringName = &""
var _ghost_tint := -1
var _target := Transform3D.IDENTITY
var _valid := false
var _yaw := 0.0
## The panel is open and the mouse is free (no ghost, no aiming).
var _menu := false
var _panel: StoreBuildPanel
var _frame: BuildModeFrame
var _check_left := 0.0
var _shop_here: StringName = &""
var _site_here: StringName = &""
var _hidden_held: Node3D
## Last tab before DESTROY, so leaving destroy goes back to it.
var _last_section: StringName = SECTION_SHOP
## PAINT: the wall under the crosshair {point, normal, target}
## ([method WallTint.target_at]); empty when the aim hits nothing.
var _paint_hit: Dictionary = {}


func setup(player: Player) -> void:
	_player = player
	set_process(true)


func is_cursor() -> bool:
	return active and _menu


## The side panel is open (else tucked into its strip while placing).
func menu_open() -> bool:
	return active and _menu


## The owned shop the local player stands in, or empty.
func shop_here() -> StringName:
	return _shop_here


func can_open() -> bool:
	return not active and _site_here != &""


## Home build mode in the crib before Tino's opening call ([method Story.crib_build_locked]).
func crib_locked() -> bool:
	return _site_here == SITE_HOME and _player != null and _player.is_inside_tree() \
		and Story.crib_build_locked(_player.global_position + Vector3.UP * 0.5, _player.get_tree())


func valid() -> bool:
	if source == SECTION_SHOP and site == SITE_SHOP:
		return _valid
	return _builder() != null and _builder().placement_valid


func is_home() -> bool:
	return site == SITE_HOME


## Destroy mode is on (it only runs inside build mode).
func destroying() -> bool:
	return active and _builder() != null and _builder().destroy_mode


func _builder() -> BuildController:
	return _player.builder if _player != null else null


# --------------------------------------------------------------------------
# Input (called by the player before its own handling)
# --------------------------------------------------------------------------

func handle_input(event: InputEvent) -> bool:
	if not active:
		if not UIManager.gameplay_has_focus():
			return false
		if event.is_action_pressed(&"customize_store") and _shop_here != &"":
			_refresh_site()
			if can_open():
				open()
				return true
			return false
		if event.is_action_pressed(&"toggle_build"):
			_refresh_site()
			if can_open() and crib_locked():
				Sfx.play_ui(&"ui_error", -16.0)
				UIManager.toast(Story.CRIB_BUILD_LOCK_TEXT, UIManager.ToastKind.WARN, 2.0)
				return true
			if can_open():
				open()
				return true
			# On a controller the build button is also drag body: out of
			# your own place it drags instead of warning (while dragging is on).
			if event.is_action(&"drag_body") and CarryController.BODY_DRAG_ENABLED:
				return false
			Sfx.play_ui(&"ui_error", -16.0)
			UIManager.toast("Build mode works in your own place: your flat, the garage, "
				+ "the crew HQ or a shop the crew owns.", UIManager.ToastKind.WARN, 2.4)
			return true
		return false
	# B here is the panel. First: a controller has build and customize store
	# on one button, so it toggles the panel and Start / B leave.
	if event.is_action_pressed(&"toggle_build"):
		set_menu(not _menu)
		return true
	if event.is_action_pressed(&"customize_store") or event.is_action_pressed(&"ui_pause"):
		cancel()
		return true
	if event.is_action_pressed(&"build_destroy_mode"):
		set_destroying(not destroying())
		return true
	if _menu:
		# The mouse is free. Clicks on the panel never get here; one that
		# misses it must not shoot or throw. RMB still removes what it hits.
		if event is InputEventMouseButton:
			var click := event as InputEventMouseButton
			if click.pressed and click.button_index == MOUSE_BUTTON_RIGHT:
				remove_on_ray(_mouse_ray())
			return true
		return _blocked(event)
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		var wheel := (event as InputEventMouseButton).button_index
		if wheel == MOUSE_BUTTON_WHEEL_UP or wheel == MOUSE_BUTTON_WHEEL_DOWN:
			rotate_ghost(1 if wheel == MOUSE_BUTTON_WHEEL_UP else -1)
			return true
	if event.is_action_pressed(&"build_rotate"):
		rotate_ghost(1)
		return true
	if event.is_action_pressed(&"use_item"):
		primary()
		return true
	if event.is_action_pressed(&"alt_use_item"):
		if not destroying():
			_alt_aim()
		return true
	return _blocked(event)


## Nothing else that would throw, drop, build or swap the hidden quick slot
## while building.
func _blocked(event: InputEvent) -> bool:
	for action: StringName in [&"drop_item", &"build_destroy_mode", &"drag_body", &"build_rotate",
			&"hotbar_next", &"hotbar_prev", &"use_item", &"alt_use_item"]:
		if InputMap.has_action(action) and event.is_action(action):
			return true
	for i in range(1, 10):
		var slot := StringName("hotbar_%d" % i)
		if InputMap.has_action(slot) and event.is_action(slot):
			return true
	return false


# --------------------------------------------------------------------------
# Session
# --------------------------------------------------------------------------

## Opens build mode where the player stands. [param start]: the first tab
## (default: SHOP in a shop, INVENTORY at home when the bag has a kit).
func open(start: StringName = &"") -> void:
	if _player == null or _site_here == &"" or crib_locked():
		return
	site = _site_here
	business = _shop_here if site == SITE_SHOP else &""
	active = true
	_yaw = 0.0
	selected = &""
	source = &""
	_menu = true
	tab = sub_tabs()[0][0] if not sub_tabs().is_empty() else &""
	if start == &"":
		start = SECTION_BAG if site == SITE_HOME and not bag_rows().is_empty() else SECTION_SHOP
	section = start
	_last_section = start
	var builder := _builder()
	if builder != null:
		builder.cancel_build()
		builder.set_destroy_mode(false)
		builder.block_check = _basket_blocks
	if _player.inventory != null and not _player.inventory.changed.is_connected(_on_bag_changed):
		_player.inventory.changed.connect(_on_bag_changed)
	_build_ui()
	_apply_mouse()
	# Empty hands while building: the held item would block the view.
	_player._apply_view_mode()
	_hide_held(true)
	Sfx.play_ui(&"ui_open", -10.0)
	changed.emit()


## Leave without buying: the basket and the removal marks are dropped.
func cancel() -> void:
	if not active:
		return
	var had := not pending.is_empty() or not removals.is_empty()
	_clear_basket()
	_close()
	if had:
		UIManager.toast("Basket dropped." if site == SITE_HOME else "Fit-out cancelled.",
			UIManager.ToastKind.INFO, 2.0)


## Drop the basket but keep building.
func clear_basket() -> void:
	_clear_basket()
	Sfx.play_ui(&"ui_click", -12.0)
	changed.emit()


func purchase() -> void:
	if not active:
		return
	if pending.is_empty() and removals.is_empty():
		UIManager.toast("The basket is empty.", UIManager.ToastKind.WARN, 2.0)
		return
	var due := basket_due()
	if due > funds():
		var short := GameState.format_money(due - funds())
		UIManager.toast(("You're %s short." if site == SITE_HOME else "The family bank is short %s.") % short,
			UIManager.ToastKind.ERROR, 2.4)
		Sfx.play_ui(&"ui_error", -14.0)
		return
	var places: Array = []
	for row: Dictionary in pending:
		places.append([row["item"], row["xform"]])
	if site == SITE_HOME:
		_builder().request_buy_place(places)
	else:
		var names: Array = []
		for prop: Node3D in removals:
			if is_instance_valid(prop):
				names.append(String(prop.name))
		Stores.request_fitout(business, places, names)
	_clear_basket()
	Sfx.play_ui(&"money", -8.0)
	changed.emit()


## What PURCHASE pays from: at home the player's cash, the rest by card
## ([CardSellers.BUILD_SHOP]); the family bank in a shop.
func funds() -> int:
	if site == SITE_HOME:
		return GameState.funds_for(CardSellers.BUILD_SHOP, _player)
	return GameState.bank_balance()


func _close() -> void:
	active = false
	_menu = false
	var builder := _builder()
	if builder != null:
		builder.cancel_build()
		builder.set_destroy_mode(false)
		builder.block_check = Callable()
	if _player != null and _player.inventory != null and _player.inventory.changed.is_connected(_on_bag_changed):
		_player.inventory.changed.disconnect(_on_bag_changed)
	selected = &""
	source = &""
	_paint_hit = {}
	WallTint.set_preview("", &"")
	_apply_mouse()
	if _player != null:
		_player._apply_view_mode()
	_hide_held(false)
	_free_ghost()
	for node: Variant in [_panel, _frame]:
		if is_instance_valid(node):
			(node as Node).queue_free()
	_panel = null
	_frame = null
	changed.emit()


func _clear_basket() -> void:
	for row: Dictionary in pending:
		if is_instance_valid(row["node"]):
			(row["node"] as Node).queue_free()
	pending.clear()
	for prop: Node3D in removals:
		_fade(prop, false)
	removals.clear()


func _on_bag_changed() -> void:
	if active and section == SECTION_BAG:
		changed.emit()


# --------------------------------------------------------------------------
# Tabs and picking pieces
# --------------------------------------------------------------------------

## The panel's tabs here: PAINT only in an owned flat, building or garage.
func sections() -> Array:
	var out: Array = []
	for row: Array in SECTIONS:
		if row[0] == SECTION_PAINT and not (is_home() and WallTint.can_paint_here(_player)):
			continue
		out.append(row)
	return out


## INVENTORY / SHOP / DESTROY / PAINT.
func set_section(id: StringName) -> void:
	if not active:
		return
	if id == SECTION_DESTROY:
		set_destroying(true)
		return
	if destroying():
		_builder().set_destroy_mode(false)
	_deselect()
	section = id
	_last_section = id
	changed.emit()


## SHOP sub-tab.
func set_tab(id: StringName) -> void:
	tab = id
	changed.emit()


## Turn destroy mode on (the panel tucks away so the aim picks what goes) or off.
func set_destroying(on: bool) -> void:
	if not active:
		return
	var builder := _builder()
	if builder == null:
		return
	if on:
		_deselect()
		builder.set_destroy_mode(true)
		if not builder.destroy_mode:
			return
		if section != SECTION_DESTROY:
			_last_section = section
		section = SECTION_DESTROY
		if _menu:
			set_menu(false)
	else:
		builder.set_destroy_mode(false)
		if section == SECTION_DESTROY:
			section = _last_section
	changed.emit()


## SHOP sub-tabs as [id, LABEL] rows; home rows add their glyph
## ([constant FurnitureCatalog.TABS]) as a third entry. Home labels are
## translated before they go upper case (the catalog holds "Couches & Beds").
func sub_tabs() -> Array:
	if site == SITE_SHOP:
		return StoreCatalog.FITOUT_TABS
	var out: Array = []
	for row: Dictionary in FurnitureCatalog.TABS:
		out.append([StringName(row["id"]), Loc.upper(tr(String(row["label"]))), StringName(row.get("glyph", &"box"))])
	return out


## SHOP cards for the current sub-tab: {item, price}.
func shop_rows() -> Array[Dictionary]:
	if site == SITE_SHOP:
		return StoreCatalog.fitout_rows(tab, business)
	var out: Array[Dictionary] = []
	for id: StringName in home_stock(tab):
		out.append({"item": id, "price": home_price(id)})
	return out


## INVENTORY cards: the kit box in the hands, then every placeable kit in the
## bag. {item, count, paid, held}; unpaid shop goods show locked.
func bag_rows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _player == null or _player.inventory == null:
		return out
	var seen := {}
	var held := _player.carry.holding as ItemPickup if _player.carry != null else null
	if held != null and is_instance_valid(held) and not held.is_hand_proxy():
		var machine := ItemDB.get_item(held.item_id)
		if machine != null and machine.is_placeable() and not BuildController.is_mountable(machine.id):
			seen[machine.id] = true
			out.append({"item": machine.id, "count": held.count, "paid": held.count if held.unpaid == "" else 0,
				"held": true})
	var inv := _player.inventory
	for i in inv.slots.size():
		var id := inv.slot_id(i)
		if id == &"" or seen.has(id):
			continue
		var item := ItemDB.get_item(id)
		if item == null or not item.is_placeable() or BuildController.is_mountable(id):
			continue
		seen[id] = true
		out.append({"item": id, "count": inv.count_of(id), "paid": inv.paid_count(id), "held": false})
	return out


## Furniture build mode sells at home: the furniture store's placeable stock
## for [param sub] ([FurnitureCatalog] tab), tier-gated like the store.
static func home_stock(sub: StringName) -> Array[StringName]:
	var out: Array[StringName] = []
	for id: StringName in FurnitureCatalog.ids_for(sub):
		var item := ItemDB.get_item(id)
		if item == null or not item.is_placeable() or BuildController.is_mountable(id):
			continue
		if GameState != null and item.unlock_tier > GameState.tier:
			continue
		out.append(id)
	return out


## The furniture store's price for [param id].
static func home_price(id: StringName) -> int:
	return Npc.shop_price(ItemDB.get_item(id))


## What one [param id] costs from the SHOP tab here.
func price_of(id: StringName) -> int:
	if site == SITE_HOME:
		return home_price(id)
	return int(StoreCatalog.fitout_row(id).get("price", 0))


## Pick the piece to place: the panel tucks away and its ghost comes up.
## [param from_bag]: an INVENTORY card (default: the open tab's).
func select(item: StringName, from_bag: Variant = null) -> void:
	var bag: bool = section == SECTION_BAG if from_bag == null else bool(from_bag)
	if bag:
		var data := ItemDB.get_item(item)
		if data == null or _builder() == null or not _builder().can_build(data):
			Sfx.play_ui(&"ui_error", -16.0)
			UIManager.toast("Pay for it first.", UIManager.ToastKind.WARN, 1.6)
			return
	elif site == SITE_SHOP:
		if not StoreCatalog.fitout_allowed(business, item):
			return
		tab = StringName(StoreCatalog.fitout_row(item)["tab"])
	elif not home_stock(&"all").has(item):
		return
	if destroying():
		_builder().set_destroy_mode(false)
		section = _last_section
	_disarm()
	selected = item
	source = SECTION_BAG if bag else SECTION_SHOP
	_free_ghost()
	if _menu and active:
		# Emits changed itself (once per click: each is a panel refresh).
		set_menu(false)
		return
	elif not _menu:
		_arm()
	changed.emit()


func _deselect() -> void:
	_disarm()
	selected = &""
	source = &""
	_free_ghost()
	_paint_hit = {}
	WallTint.set_preview("", &"")


## A PAINT card: [param id] ([constant WallTint.PALETTE] or
## [constant WallTint.ORIGINAL]) goes on the brush, the panel tucks away and
## the aimed room's walls show it.
func pick_paint(id: StringName) -> void:
	if not active or not WallTint.is_colour(id):
		return
	if destroying():
		_builder().set_destroy_mode(false)
	_disarm()
	_free_ghost()
	section = SECTION_PAINT
	_last_section = SECTION_PAINT
	selected = id
	source = SECTION_PAINT
	if _menu:
		set_menu(false)
		return
	changed.emit()


## The colour on the brush, or &"".
func paint_colour() -> StringName:
	return selected if source == SECTION_PAINT else &""


## The selected bag or home SHOP piece goes on [BuildController]'s ghost (the
## same rules as placing from the bag). Shop fit-out pieces use this
## controller's own ghost.
func _arm() -> void:
	var builder := _builder()
	var item := ItemDB.get_item(selected)
	if builder == null or item == null or _menu or not active:
		return
	if source == SECTION_BAG:
		builder.begin_build(item)
	elif source == SECTION_SHOP and site == SITE_HOME:
		builder.begin_build(item, true)


func _disarm() -> void:
	var builder := _builder()
	if builder != null and builder.is_building():
		builder.cancel_build()


## Open the panel with the mouse free, or tuck it into its strip and aim.
func set_menu(on: bool) -> void:
	if not active:
		return
	var was := _menu
	_menu = on
	_apply_mouse()
	if _ghost != null and on:
		_ghost.visible = false
	if on:
		_disarm()
	else:
		_arm()
	if _panel != null and is_instance_valid(_panel):
		_panel.set_open(on)
	if was != on:
		Sfx.play_ui(&"ui_open" if on else &"ui_close", -14.0)
	changed.emit()


func rotate_ghost(step: int) -> void:
	if source == SECTION_SHOP and site == SITE_SHOP:
		_yaw = wrapf(_yaw + ROTATE_STEP * float(step), -PI, PI)
		Sfx.play_ui(&"ui_click", -22.0)
	elif _builder() != null and _builder().is_building():
		_builder().rotate_step(float(step))


## LMB while aiming: put down the piece being moved, take down (destroy),
## place from the bag, or put the SHOP piece in the basket.
func primary() -> void:
	var builder := _builder()
	if builder != null and builder.is_moving():
		builder.handle_use()
		changed.emit()
		return
	if section == SECTION_DESTROY:
		if builder != null and not builder.destroy_mode:
			set_destroying(true)
		if builder != null and builder.destroy_mode:
			builder.handle_use()
		return
	if section == SECTION_PAINT:
		_paint()
		return
	if source == SECTION_BAG:
		if builder != null and builder.is_building():
			builder.handle_use()
		else:
			_pick_first()
		return
	if source == SECTION_SHOP and site == SITE_HOME:
		_add_home_piece()
		return
	place()


func _pick_first() -> void:
	Sfx.play_ui(&"ui_error", -16.0)
	UIManager.toast("Pick a piece first.", UIManager.ToastKind.INFO, 1.6)


# --------------------------------------------------------------------------
# Paint
# --------------------------------------------------------------------------

## LMB with a colour on the brush: the host paints the aimed room.
func _paint() -> void:
	var colour := paint_colour()
	if colour == &"":
		Sfx.play_ui(&"ui_error", -16.0)
		UIManager.toast("Pick a colour first.", UIManager.ToastKind.INFO, 1.6)
		return
	var target: Dictionary = _paint_hit.get("target", {})
	if target.is_empty() or target.has("why"):
		Sfx.play_ui(&"ui_error", -16.0)
		UIManager.toast(String(target.get("why", "Walls only.")), UIManager.ToastKind.WARN, 1.4)
		return
	if GameState.wall_tint(String(target["key"])) == colour:
		return
	var cash := funds()
	if colour != WallTint.ORIGINAL and cash < WallTint.PRICE:
		Sfx.play_ui(&"ui_error", -14.0)
		UIManager.toast("You're %s short." % GameState.format_money(WallTint.PRICE - cash),
			UIManager.ToastKind.ERROR, 2.0)
		return
	_builder().request_paint(_paint_hit["point"], _paint_hit["normal"], colour)
	Sfx.play_ui(&"place", -8.0)


## The wall under the crosshair previews the colour on the brush.
func _update_paint() -> void:
	var colour := paint_colour()
	if colour == &"" or _menu or not active or _player == null:
		if not _paint_hit.is_empty() or WallTint.preview_key() != "":
			_paint_hit = {}
			WallTint.set_preview("", &"")
		return
	var params := PhysicsRayQueryParameters3D.create(_player.aim_origin(),
		_player.aim_origin() + _player.aim_direction() * REACH, PLACE_MASK)
	params.exclude = [_player.get_rid()]
	var hit := _player.get_world_3d().direct_space_state.intersect_ray(params)
	if hit.is_empty():
		_paint_hit = {}
		WallTint.set_preview("", &"")
		return
	var target := WallTint.target_at(hit["position"], hit["normal"], hit["collider"], _player, get_tree())
	_paint_hit = {"point": hit["position"], "normal": hit["normal"], "target": target}
	WallTint.set_preview(String(target.get("key", "")), colour)


# --------------------------------------------------------------------------
# Basket
# --------------------------------------------------------------------------

## Basket rows for the HUD basket: {item, name, count, total, remove}
## (removals have a negative total).
func basket_lines() -> Array[Dictionary]:
	var counts := {}
	var order: Array[StringName] = []
	for row: Dictionary in pending:
		var id: StringName = row["item"]
		if not counts.has(id):
			order.append(id)
		counts[id] = int(counts.get(id, 0)) + 1
	var out: Array[Dictionary] = []
	for id: StringName in order:
		out.append({"item": id, "name": ItemDB.display_name(id), "count": int(counts[id]),
			"total": price_of(id) * int(counts[id]), "remove": false})
	for prop: Node3D in removals:
		if not is_instance_valid(prop):
			continue
		var id := StringName(prop.get_meta(&"prop_item_id", &""))
		out.append({"item": id, "name": "Remove %s" % ItemDB.display_name(id), "count": 1,
			"total": -_refund_of(id), "remove": true})
	return out


## What PURCHASE takes (negative: money back).
func basket_due() -> int:
	var due := 0
	for row: Dictionary in pending:
		due += price_of(row["item"])
	for prop: Node3D in removals:
		if is_instance_valid(prop):
			due -= _refund_of(StringName(prop.get_meta(&"prop_item_id", &"")))
	return due


func _refund_of(id: StringName) -> int:
	return roundi(float(StoreCatalog.fitout_row(id).get("price", 0)) * StoreCatalog.REFUND)


## Shelves the shop would have after PURCHASE.
func shelves_after() -> int:
	var n := Stores.shelf_count(business) if business != &"" else 0
	for row: Dictionary in pending:
		if StoreCatalog.is_shelf_item(StringName(row["item"])):
			n += 1
	for prop: Node3D in removals:
		if is_instance_valid(prop) and StoreCatalog.is_shelf_item(StringName(prop.get_meta(&"prop_item_id", &""))):
			n -= 1
	return n


## [BuildController.block_check]: true when [param item] at [param xform]
## would overlap a basket piece (rugs only clash with rugs).
func _basket_blocks(item: ItemData, xform: Transform3D) -> bool:
	if item == null:
		return false
	var rug := StoreCatalog.is_rug(item.id)
	var box := (xform * footprint(item)).grow(-0.05)
	for row: Dictionary in pending:
		var other := ItemDB.get_item(row["item"])
		if other == null or rug != StoreCatalog.is_rug(other.id):
			continue
		if box.intersects((row["xform"] as Transform3D) * footprint(other)):
			return true
	return false


# --------------------------------------------------------------------------
# Place / remove
# --------------------------------------------------------------------------

## Shop fit-out piece into the basket (this controller's ghost).
func place() -> void:
	if selected == &"":
		_pick_first()
		return
	if not _valid:
		Sfx.play_ui(&"ui_error", -16.0)
		if why != "":
			UIManager.toast(why, UIManager.ToastKind.WARN, 1.4)
		return
	_add_pending(selected, _target)


## Home SHOP piece into the basket where [BuildController]'s ghost stands.
func _add_home_piece() -> void:
	var builder := _builder()
	if builder == null or not builder.is_catalog_build():
		_pick_first()
		return
	if not builder.placement_valid:
		Sfx.play_ui(&"ui_error", -16.0)
		UIManager.toast("Can't go there.", UIManager.ToastKind.WARN, 1.4)
		return
	_add_pending(selected, builder.target_transform())


func _add_pending(item: StringName, xform: Transform3D) -> void:
	var node := _make_preview(item, BuildController.GhostTint.BASKET)
	if node == null:
		return
	node.global_transform = xform
	pending.append({"item": item, "xform": xform, "node": node})
	Sfx.play_ui(&"place", -8.0)
	changed.emit()


## Aiming with nothing picked: the placed piece under the crosshair wears the
## build outline and RMB moves it ([method BuildController.move_target_on_aim]).
func aiming_free() -> bool:
	return active and not _menu and selected == &""


## RMB while aiming: a move in progress is called off (the piece shows where it
## stood); with nothing picked, the placed piece under the crosshair turns into
## the ghost to move; else [method remove_on_ray].
func _alt_aim() -> void:
	var builder := _builder()
	if builder != null and builder.is_moving():
		builder.cancel_build()
		Sfx.play_ui(&"ui_close", -14.0)
		changed.emit()
		return
	var ray := _aim_ray()
	if builder != null and not ray.is_empty() and _pending_on_ray(ray[0], ray[1], ray[2]) < 0:
		var prop := builder.move_target_on_aim()
		if prop != null and builder.begin_move(prop):
			changed.emit()
			return
	remove_on_ray(ray)


## RMB along [param ray] ([from, dir, reach]): a basket piece goes back out;
## in a shop a placed one is marked for removal (or unmarked).
func remove_on_ray(ray: Array) -> void:
	if ray.is_empty():
		return
	var from: Vector3 = ray[0]
	var dir: Vector3 = ray[1]
	var reach: float = ray[2]
	var index := _pending_on_ray(from, dir, reach)
	if index >= 0:
		var node: Variant = pending[index]["node"]
		if is_instance_valid(node):
			(node as Node).queue_free()
		pending.remove_at(index)
		Sfx.play_ui(&"ui_click", -10.0)
		changed.emit()
		return
	if site == SITE_HOME:
		Sfx.play_ui(&"ui_error", -18.0)
		UIManager.toast("RMB moves what you aim at. %s DESTROY takes it down."
			% InputHints.key_label(&"build_destroy_mode"), UIManager.ToastKind.INFO, 2.0)
		return
	var prop := _placed_on_ray(from, dir, reach)
	if prop == null:
		Sfx.play_ui(&"ui_error", -18.0)
		UIManager.toast("Point at something placed in this shop.", UIManager.ToastKind.INFO, 1.4)
		return
	if removals.has(prop):
		removals.erase(prop)
		_fade(prop, false)
	else:
		removals.append(prop)
		_fade(prop, true)
	Sfx.play_ui(&"ui_click", -10.0)
	changed.emit()


## [from, dir, reach] along the crosshair.
func _aim_ray() -> Array:
	if _player == null:
		return []
	return [_player.aim_origin(), _player.aim_direction(), REACH]


## [from, dir, reach] from the camera through the mouse cursor.
func _mouse_ray() -> Array:
	var view := _player.get_viewport() if _player != null else null
	var camera := view.get_camera_3d() if view != null else null
	if camera == null:
		return []
	var mouse := view.get_mouse_position()
	return [camera.project_ray_origin(mouse), camera.project_ray_normal(mouse), MOUSE_REACH]


func _pending_on_ray(from: Vector3, dir: Vector3, reach: float) -> int:
	var best := -1
	var best_d := reach
	for i in pending.size():
		var item := ItemDB.get_item(pending[i]["item"])
		if item == null:
			continue
		var to_local := (pending[i]["xform"] as Transform3D).affine_inverse()
		var hit: Variant = footprint(item).intersects_ray(to_local * from, to_local.basis * dir)
		if hit == null:
			continue
		var d := from.distance_to((pending[i]["xform"] as Transform3D) * (hit as Vector3))
		if d < best_d:
			best_d = d
			best = i
	return best


func _placed_on_ray(from: Vector3, dir: Vector3, reach: float) -> Node3D:
	var world := WorldRuntime.current
	if world == null:
		return null
	var params := PhysicsRayQueryParameters3D.create(from, from + dir * reach, PICK_MASK)
	params.exclude = [_player.get_rid()]
	var hit := _player.get_world_3d().direct_space_state.intersect_ray(params)
	if hit.is_empty():
		return null
	var node := hit["collider"] as Node
	while node != null and node.get_parent() != world.props_root:
		node = node.get_parent()
	if node == null or not Stores.fitout_nodes(business).has(node as Node3D):
		return null
	return node as Node3D


## Placed piece marked for removal: see-through until PURCHASE or cancel.
func _fade(prop: Node3D, on: bool) -> void:
	if not is_instance_valid(prop):
		return
	for node: Node in prop.find_children("*", "GeometryInstance3D", true, false):
		(node as GeometryInstance3D).transparency = REMOVE_FADE if on else 0.0


## Local-space box the piece takes up (wall pieces stand off the wall on +Z).
static func footprint(item: ItemData) -> AABB:
	var s := item.placement_size
	if item.wall_forward_z:
		return AABB(Vector3(-s.x * 0.5, -s.y * 0.5, 0.0), s)
	return AABB(Vector3(-s.x * 0.5, 0.0, -s.z * 0.5), s)


# --------------------------------------------------------------------------
# Ghost
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _player == null or not _player.is_local:
		return
	_check_left -= delta
	if _check_left <= 0.0:
		_check_left = 0.25
		_refresh_site()
	if not active:
		return
	if _site_here != site or (site == SITE_SHOP and _shop_here != business) \
			or _player == null or _player.is_dead() or _player.is_in_vehicle():
		cancel()
		return
	# The last kit of a bag piece went down: back to the panel for the next one.
	if source == SECTION_BAG and selected != &"" and not _menu \
			and (_builder() == null or not _builder().is_building()):
		selected = &""
		source = &""
		set_menu(true)
	if not UIManager.gameplay_has_focus():
		if _ghost != null:
			_ghost.visible = false
		return
	# A window closing (pause menu) captures the mouse again under the open panel.
	if _menu and Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		_apply_mouse()
	_update_ghost()
	_update_paint()


func _refresh_site() -> void:
	_shop_here = _resolve_shop()
	if _shop_here != &"":
		_site_here = SITE_SHOP
	elif _home_here():
		_site_here = SITE_HOME
	else:
		_site_here = &""


func _resolve_shop() -> StringName:
	if _player == null or not _player.is_inside_tree() or Stores == null:
		return &""
	var id := Stores.shop_at(_player.global_position)
	return id if id != &"" and Stores.owned(id) else &""


## The player stands in an [ApartmentZone] that lets them build.
func _home_here() -> bool:
	if _player == null or not _player.is_inside_tree():
		return false
	return ApartmentZone.contains_player(_player) \
		and ApartmentZone.allows_at(_player.global_position + Vector3.UP * 0.9, _player)


func _update_ghost() -> void:
	var item := ItemDB.get_item(selected)
	if item == null or _menu or source != SECTION_SHOP or site != SITE_SHOP:
		if _ghost != null:
			_ghost.visible = false
		_set_valid(false, "")
		return
	if _ghost == null or _ghost_item != selected:
		_free_ghost()
		_ghost = _make_preview(selected, BuildController.GhostTint.OK)
		_ghost_item = selected
		_ghost_tint = BuildController.GhostTint.OK
	if _ghost == null:
		return
	var hit := _raycast()
	if hit.is_empty():
		_ghost.visible = false
		_set_valid(false, "Aim at the shop floor.")
		return
	var point: Vector3 = hit["position"]
	var normal: Vector3 = hit["normal"]
	var on_floor := normal.dot(Vector3.UP) > 0.6
	var on_wall := absf(normal.dot(Vector3.UP)) < 0.5
	if item.wall_only:
		on_floor = false
	if not on_floor and not (item.allow_walls and on_wall):
		_ghost.visible = false
		_set_valid(false, "Hang that on a wall." if item.wall_only else "Put that on the floor.")
		return
	if BuildController.grid_snap_held() and item.placement_grid > 0.0:
		point = BuildController.snap_to_surface(point, normal, item.placement_grid)
	var basis: Basis
	if on_floor:
		basis = Basis(Vector3.UP, _face_player(point) + _yaw)
	else:
		basis = BuildController.basis_from_surface(normal, _yaw, item.wall_forward_z)
	_target = Transform3D(basis, point)
	_ghost.visible = true
	_ghost.global_transform = _target
	_set_valid(_check(item, _target).is_empty(), _check(item, _target))


## "" when [param item] can go at [param xform].
func _check(item: ItemData, xform: Transform3D) -> String:
	if not Stores.in_shop(business, xform.origin):
		return "Keep it inside the shop."
	if StoreCatalog.is_shelf_item(item.id) and shelves_after() >= StoreCatalog.MAX_SHELVES:
		return "A shop holds %d sale shelves at most." % StoreCatalog.MAX_SHELVES
	var rug := StoreCatalog.is_rug(item.id)
	if not rug and BuildController.is_footprint_blocked(_player.get_world_3d(), item, xform,
			_player.get_rid(), _ghost_rids()):
		return "Something is in the way."
	if _basket_blocks(item, xform):
		return "Something is in the way."
	return ""


func _set_valid(ok: bool, reason: String) -> void:
	_valid = ok
	why = reason
	var tint := BuildController.GhostTint.OK if ok else BuildController.GhostTint.BAD
	if _ghost != null and tint != _ghost_tint:
		_ghost_tint = tint
		BuildController.ghost_look(_ghost, tint)


## Floor pieces face the player (in 90 degree steps, R turns them further).
func _face_player(point: Vector3) -> float:
	var to := _player.global_position - point
	return snappedf(atan2(to.x, to.z), PI * 0.5)


func _raycast() -> Dictionary:
	var eye := BuildController.steady_aim(_player)
	var params := PhysicsRayQueryParameters3D.create(eye.origin, eye.origin - eye.basis.z * REACH, PLACE_MASK)
	var skip: Array[RID] = [_player.get_rid()]
	skip.append_array(_ghost_rids())
	params.exclude = skip
	return _player.get_world_3d().direct_space_state.intersect_ray(params)


func _ghost_rids() -> Array[RID]:
	var out: Array[RID] = []
	if _ghost != null:
		for node: Node in _ghost.find_children("*", "CollisionObject3D", true, false):
			out.append((node as CollisionObject3D).get_rid())
		if _ghost is CollisionObject3D:
			out.append((_ghost as CollisionObject3D).get_rid())
	return out


## A see-through copy of [param item_id] in the [param tint] ghost look.
func _make_preview(item_id: StringName, tint: BuildController.GhostTint) -> Node3D:
	var item := ItemDB.get_item(item_id)
	var host := BuildController.net_local(WorldRuntime.current.local_fx) if WorldRuntime.current != null else null
	if item == null or host == null:
		return null
	var preview := Placeholder.placeable_visual_for(item)
	if preview == null:
		return null
	preview.name = "StoreBuildGhost"
	preview.set_meta(&"build_ghost", true)
	host.add_child(preview)
	BuildController.neutralize_preview(preview)
	BuildController.ghost_look(preview, tint)
	return preview


func _free_ghost() -> void:
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.queue_free()
	_ghost = null
	_ghost_item = &""


# --------------------------------------------------------------------------
# HUD: panel, trim frame, cursor, key hints
# --------------------------------------------------------------------------

## Panel and key-hint title.
func title() -> String:
	if destroying():
		return "Destroy mode"
	return "Customize store" if site == SITE_SHOP else "Build mode"


## Build mode's keys for the HUD hint box ([InputHints] rows, key + one
## word), panel open or tucked away. The panel itself shows none.
func hint_rows() -> Array:
	var rows: Array = []
	var builder := _builder()
	if destroying():
		if not _menu:
			rows.append(["use_item", "Destroy"])
		rows.append(["build_destroy_mode", "Stop"])
	elif builder != null and builder.is_moving():
		rows.append(["use_item", "Place"])
		rows.append(["WHEEL", "Rotate"])
		_grid_row(rows)
		rows.append(["alt_use_item", "Cancel"])
	elif paint_colour() != &"":
		if not _menu:
			rows.append(["use_item", "Paint"])
		rows.append(["build_destroy_mode", "Destroy"])
	else:
		if selected != &"" and not _menu:
			rows.append(["use_item", "Place" if source == SECTION_BAG else "Add"])
			rows.append(["WHEEL", "Rotate"])
			_grid_row(rows)
		if builder != null and builder.outlined_prop() != null:
			rows.append(["alt_use_item", "Move"])
		elif site == SITE_SHOP or not pending.is_empty():
			rows.append(["alt_use_item", "Remove"])
		rows.append(["build_destroy_mode", "Destroy"])
	rows.append(["toggle_build", "Hide" if _menu else "Menu"])
	rows.append(["customize_store", "Leave"])
	return rows


## Holding Alt snaps the ghost to a grid ([method BuildController.grid_snap_held]);
## a keyboard key, so no row on the pad.
static func _grid_row(rows: Array) -> void:
	if not InputHints.pad_mode:
		rows.append([OS.get_keycode_string(BuildController.GRID_SNAP_KEY), "Grid"])


func _build_ui() -> void:
	var hud := UIManager.hud_node()
	if hud == null:
		return
	_frame = BuildModeFrame.new()
	_frame.name = "StoreBuildFrame"
	_frame.destroy_source = destroying
	hud.add_child(_frame)
	_panel = StoreBuildPanel.new()
	_panel.name = "StoreBuildPanel"
	_panel.controller = self
	hud.add_child(_panel)


func _apply_mouse() -> void:
	if _menu and active:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif UIManager.gameplay_has_focus():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## The quick-slot item floating in the hands (a hand proxy) hides while
## building and comes back after.
func _hide_held(on: bool) -> void:
	if on:
		var held := _player.carry.holding as Node3D if _player != null and _player.carry != null else null
		if held != null and is_instance_valid(held) and _player.carry.is_holding_proxy():
			held.visible = false
			_hidden_held = held
		return
	if _hidden_held != null and is_instance_valid(_hidden_held):
		_hidden_held.visible = true
	_hidden_held = null
