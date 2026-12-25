class_name PayGuide
extends PanelContainer

## While the local player holds unpaid shop goods ([member ItemPickup.unpaid]),
## this shows where to pay: the drop-spot beacon ([method JobMarker.build_beacon])
## on that shop's counter ([method Stores.pay_spot]; the spot in front of the
## vendor when there is none), and a short "Pay at the counter" under the
## crosshair. Local only: nobody else sees either.

const TEXT := "Pay at the counter"
## Below the crosshair, in pixels.
const DROP := 58.0
const FADE := 0.16
## Unpaid goods are re-checked this often (the pockets walk the slots).
const CHECK_SECONDS := 0.2
const COUNTER_COLUMN := 1.6
const FLOOR_COLUMN := 2.4

var _beacon: Node3D
var _beacon_shop := ""
var _shop := ""
var _check_left := 0.0
var _label: Label


func _ready() -> void:
	name = "PayGuide"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	modulate.a = 0.0
	visible = false
	var box := StyleBoxFlat.new()
	box.bg_color = WorldPrompt.BOX_COLOR
	box.content_margin_left = 10.0
	box.content_margin_right = 10.0
	box.content_margin_top = 4.0
	box.content_margin_bottom = 5.0
	box.anti_aliasing = false
	add_theme_stylebox_override(&"panel", box)
	_label = Label.new()
	_label.text = TEXT
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.apply_label(_label, true)
	_label.add_theme_font_size_override(&"font_size", 15)
	_label.add_theme_color_override(&"font_color", WorldPrompt.KEY_COLOR)
	_label.add_theme_constant_override(&"outline_size", 0)
	add_child(_label)
	tree_exiting.connect(_drop_beacon)


func _process(delta: float) -> void:
	_check_left -= delta
	var player := UIManager.local_player as Player
	if _check_left <= 0.0:
		_check_left = CHECK_SECONDS
		_shop = owed_shop(player)
		_sync_beacon(_shop if player != null and not player.is_dead() else "")
	if _shop.is_empty() and not visible:
		return
	var live := not _shop.is_empty() and player != null and not player.is_dead()
	var show := live and UIManager.gameplay_active and not UIManager.has_blocking_window()
	var target := 1.0 if show else 0.0
	modulate.a = move_toward(modulate.a, target, delta / FADE)
	visible = modulate.a > 0.01
	if visible:
		var box := get_combined_minimum_size()
		size = box
		var screen := get_viewport_rect().size
		position = (screen * 0.5 + Vector2(-box.x * 0.5, DROP)).round()


## The shop [param player] holds unpaid goods from (hands first, then the
## pockets), or "".
static func owed_shop(player: Player) -> String:
	if player == null:
		return ""
	var held := player.carry.holding as ItemPickup if player.carry != null else null
	if held != null and is_instance_valid(held) and held.unpaid != "":
		return held.unpaid
	if player.is_pushing_cart() and player.cart.unpaid_shop() != "":
		return player.cart.unpaid_shop()
	if player.inventory == null:
		return ""
	for shop: Variant in player.inventory.unpaid_totals(StoreCatalog.unit_price):
		return String(shop)
	return ""


## Keeps the beacon on [param shop]'s pay spot ("" removes it).
func _sync_beacon(shop: String) -> void:
	if shop == _beacon_shop and (shop.is_empty() or is_instance_valid(_beacon)):
		return
	_drop_beacon()
	_beacon_shop = shop
	if shop.is_empty() or WorldRuntime.current == null or WorldRuntime.current.local_fx == null:
		return
	var spot := Stores.pay_spot(StringName(shop))
	if spot.is_empty():
		return
	_beacon = Node3D.new()
	_beacon.name = "PayGuideBeacon"
	var counter := bool(spot.get("counter", false))
	JobMarker.build_beacon(_beacon, QuestLog.WAYPOINT_YELLOW, float(spot.get("radius", 0.6)),
		COUNTER_COLUMN if counter else FLOOR_COLUMN)
	WorldRuntime.current.local_fx.add_child(_beacon)
	_beacon.global_position = spot.get("at", Vector3.ZERO)


func _drop_beacon() -> void:
	if _beacon != null and is_instance_valid(_beacon):
		_beacon.queue_free()
	_beacon = null
	_beacon_shop = ""


## The guide is up (tests).
func is_guiding() -> bool:
	return _beacon != null and is_instance_valid(_beacon)
