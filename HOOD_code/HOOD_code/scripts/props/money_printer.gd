class_name MoneyPrinter
extends StaticBody3D

## A printer that sits on a rack slot. Accrual lives on the rack; this node
## is the look/E/LMB surface: E takes it off into the hands (like a money
## bag), LMB collects the cash of every printer on its rack in one go
## ([method BuildController.handle_use], [method MoneyPrinterRack.server_collect]).
## Needs a live circuit on its rack.

var item_id: StringName = &""
var slot_index: int = -1
var rack: Node
var needs_power: bool = true
var powered: bool = false

var _interactable: Interactable
var _led: MeshInstance3D


func setup(id: StringName, host: Node, index: int) -> void:
	item_id = id
	rack = host
	slot_index = index
	name = "Printer_%d" % index


func _ready() -> void:
	_ensure_model()
	if rack == null:
		collision_layer = 0
		collision_mask = 0
		return
	add_to_group(MoneyPrinterCatalog.GROUP_PRINTER)
	collision_layer = 16
	collision_mask = 0
	set_meta(&"printer_slot", slot_index)
	_build_collision()
	_build_interactable()


func is_running() -> bool:
	if needs_power:
		return powered
	return true


func pocket() -> float:
	if rack == null or not rack.has_method("pocket_at"):
		return 0.0
	return float(rack.call("pocket_at", slot_index))


func collectable() -> int:
	return int(floor(pocket()))


## What LMB on this printer pays: the whole rack's cash
## ([method MoneyPrinterRack.cash_total]).
func rack_collectable() -> int:
	if rack != null and rack.has_method(&"cash_total"):
		return int(rack.call(&"cash_total"))
	return collectable()


func display_label() -> String:
	var item := ItemDB.get_item(item_id)
	return item.display_name if item != null else "Money Printer"


## "Hold Small Money Printer  [LMB] Collect"; the amount is the tooltip's
## ready line ([method readout_text]), so the keys never re-type while it
## climbs. [LMB] Collect only while the rack has cash; a drawn weapon keeps
## LMB, full hands keep E from taking it.
func prompt_text(player: Node) -> String:
	var label := display_label()
	var p := player as Player
	if p != null and p.carry != null and (p.carry.holds_hands_only() or p.carry.is_dragging_body()):
		return "%s  ·  hands full" % label
	var hold := "Hold %s" % label
	if not CarryController.lmb_grabs(p) or rack_collectable() <= 0:
		return hold
	return "%s  [use_item] Collect" % hold


func readout_title() -> String:
	return display_label().to_upper()


## The tooltip's last line: what LMB collects now. "Ready: $40" for a
## printer alone on its rack, "Rack ready: $75" when LMB takes the cash of
## several ([method rack_collectable]).
func readout_text() -> String:
	var cash := GameState.format_money(rack_collectable())
	if rack != null and rack.has_method(&"mounted_count") and int(rack.call(&"mounted_count")) > 1:
		return "Rack ready: %s" % cash
	return "Ready: %s" % cash


## The tooltip's state line: "Printing $300 a day", or why it is not.
func status_text() -> String:
	if not is_running():
		return "Needs Power"
	var cap := MoneyPrinterCatalog.daily_cap(item_id)
	if pocket() >= float(cap):
		return "Tray full"
	if _minted() >= float(cap):
		return "Done for today"
	return "Printing %s a day" % GameState.format_money(cap)


func status_color() -> Color:
	if not is_running():
		return UITheme.ERROR
	var cap := float(MoneyPrinterCatalog.daily_cap(item_id))
	return UITheme.WARN if pocket() >= cap or _minted() >= cap else UITheme.GOOD


## Dollars printed today (the rack's synced slot state).
func _minted() -> float:
	if rack == null or not rack.has_method(&"minted_at"):
		return 0.0
	return float(rack.call(&"minted_at", slot_index))


func apply_power(live: bool) -> void:
	powered = live
	_refresh_led()


## Every peer, a print: [param count] "+$1" floaters rise off the printer.
## They come from a pool of [constant POP_POOL] Label3Ds per printer, built on
## the first print and hidden between prints, and fade through
## [member GeometryInstance3D.transparency]: a new Label3D per print (its
## text shaped and its mesh built) and a fade through [member Label3D.modulate]
## (which rebuilds the text mesh every frame it changes) cost ~45 us a print
## and ~50 us a frame for each floater in the air (dev PC, windowed): with
## dozens of printers running, frames every second paid milliseconds for them.
func play_print_pop(count: int = 1) -> void:
	count = clampi(count, 1, POP_POOL)
	for i in count:
		_spawn_print_floater(i)


## Floaters per printer (a print shows at most this many at once).
const POP_POOL := 3
const POP_COLOR := Color(0.48, 0.94, 0.56, 1.0)
const POP_OUTLINE := Color(0.04, 0.08, 0.05, 0.9)
var _pops: Array[Label3D] = []
var _pop_tweens: Array[Tween] = []
var _pop_next := 0


func _pop_label(slot: int) -> Label3D:
	if slot < _pops.size() and is_instance_valid(_pops[slot]):
		if _pop_tweens[slot] != null and _pop_tweens[slot].is_valid():
			_pop_tweens[slot].kill()
		return _pops[slot]
	var label := Label3D.new()
	label.name = "PrintPop%d" % slot
	label.text = "+%s" % GameState.format_money(1)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.double_sided = true
	label.no_depth_test = true
	label.pixel_size = 0.003
	label.font_size = 36
	label.outline_size = 10
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.modulate = POP_COLOR
	label.outline_modulate = POP_OUTLINE
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	UITheme.apply_label3d(label, true)
	add_child(label)
	while _pops.size() <= slot:
		_pops.append(null)
		_pop_tweens.append(null)
	_pops[slot] = label
	return label


## A hidden floater's slot first (one floater a printer in steady printing),
## then a new one up to [constant POP_POOL], then the oldest in turn.
func _free_pop_slot() -> int:
	for i in _pops.size():
		if is_instance_valid(_pops[i]) and not _pops[i].visible:
			return i
	if _pops.size() < POP_POOL:
		return _pops.size()
	_pop_next = (_pop_next + 1) % POP_POOL
	return _pop_next


func _spawn_print_floater(stagger: int) -> void:
	var slot := _free_pop_slot()
	var label := _pop_label(slot)
	var box := MoneyPrinterCatalog.printer_box(item_id)
	var start_y := box.y + 0.06
	label.position = Vector3(randf_range(-0.07, 0.07), start_y, randf_range(-0.04, 0.04))
	label.scale = Vector3(0.42, 0.42, 0.42)
	# Fully faded until its turn: the same alpha curve the modulate fade drew.
	label.transparency = 1.0
	label.visible = true
	var delay := float(stagger) * 0.09
	var tween := create_tween()
	_pop_tweens[slot] = tween
	if delay > 0.0:
		tween.tween_interval(delay)
	tween.set_parallel(true)
	tween.tween_property(label, ^"position:y", start_y + 0.46, 0.72)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(label, ^"scale", Vector3(1.18, 1.18, 1.18), 0.16)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(label, ^"transparency", 0.0, 0.08)
	tween.tween_property(label, ^"scale", Vector3(0.7, 0.7, 0.7), 0.34)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN).set_delay(0.34)
	tween.tween_property(label, ^"transparency", 1.0, 0.3).set_delay(0.4)
	tween.chain()
	tween.tween_callback(label.hide)


func _ensure_model() -> void:
	if get_node_or_null("Model") != null:
		return
	var packed := MoneyPrinterCatalog.printer_model(item_id)
	if packed != null:
		var inst := packed.instantiate()
		if inst != null:
			inst.name = "Model"
			add_child(inst)
			return
	_build_placeholder_visual()


func _build_placeholder_visual() -> void:
	var box := MoneyPrinterCatalog.printer_box(item_id)
	var visual := Node3D.new()
	visual.name = "Model"
	add_child(visual)
	var body := MeshInstance3D.new()
	body.name = "Body"
	var mesh := BoxMesh.new()
	mesh.size = box
	body.mesh = mesh
	body.position.y = box.y * 0.5
	body.material_override = RetroStyle.material(
		MoneyPrinterCatalog.printer_tint(item_id), RetroStyle.TextureKind.METAL)
	visual.add_child(body)


func _build_collision() -> void:
	if get_node_or_null("Shape") != null:
		return
	var box := MoneyPrinterCatalog.printer_box(item_id)
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	var hull := BoxShape3D.new()
	hull.size = box
	shape.shape = hull
	shape.position.y = box.y * 0.5
	add_child(shape)


func _build_interactable() -> void:
	_interactable = Interactable.new()
	_interactable.name = "Interactable"
	_interactable.display_name = display_label()
	_interactable.verb = "Hold"
	_interactable.marker_hollow = true
	_interactable.max_distance = MoneyPrinterCatalog.REACH
	_interactable.visual_root_path = ^".."
	_interactable.prompt_height_offset = 0.12
	_interactable.prompt_provider = prompt_text
	_interactable.interacted.connect(_on_interacted)
	add_child(_interactable)

	var box := MoneyPrinterCatalog.printer_box(item_id)
	var volume := CollisionShape3D.new()
	var vol_box := BoxShape3D.new()
	vol_box.size = box * Vector3(1.04, 1.12, 1.04)
	volume.shape = vol_box
	volume.position.y = box.y * 0.55
	_interactable.add_child(volume)
	_interactable.refresh_visuals()


func _refresh_led() -> void:
	if _led == null:
		return
	var on := is_running()
	_led.material_override = RetroStyle.material(
		Color(0.35, 0.95, 0.48) if on else Color(0.28, 0.16, 0.14),
		RetroStyle.TextureKind.FLAT, Vector2.ONE, 1.6 if on else 0.0)


## Server, E: off the shelf into the hands ([method MoneyPrinterRack.server_take]).
func _on_interacted(player: Node) -> void:
	if rack == null or not rack.has_method("server_take") or not (player is Player):
		return
	rack.call("server_take", slot_index, player)
