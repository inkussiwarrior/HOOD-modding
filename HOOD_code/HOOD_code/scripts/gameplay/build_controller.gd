class_name BuildController
extends Node3D

## Placement and demolition, attached to the Player.
##
## Furniture only builds and demolishes inside [ApartmentZone] (an item with
## [member ItemData.place_anywhere], the trap bomb, goes up anywhere). Furniture
## and grow-op gear place from build mode only (B, [StoreBuildController],
## [method begin_build]), which is also the only way into destroy mode
## ([method set_destroy_mode]). Outside build mode only the trap bomb aims a
## ghost from the quick slot: LMB places, R rotates. A kit box held in the
## hands (LMB off the floor) is just a box; the hands hide the slot's ghost
## meanwhile. Heist tools such as the drill use [DrillController] and are not
## gated by the apartment.
##
## Outside build mode RMB on a placed [member ItemData.quick_pickup] prop in
## your own zone puts it straight back in the bag ([method try_quick_pickup]).
##
## In build mode the placed prop under the crosshair wears a white outline
## (red while destroying). Not destroying, RMB on it turns it into the ghost
## ([method begin_move]): LMB puts it down there ([method confirm_move]) with
## everything it holds; RMB again, B or leaving puts it back.
##
## Mounting is the exception: a printer held at a rack, a pan at a stove, or
## food at an open microwave shows the socket it would snap onto, and RMB puts
## it there.

signal preview_changed(item: ItemData, valid: bool)

const MAX_REACH := 5.0
const PLACE_MASK := 1 | 16          # World + PlacedProp
const OVERLAP_MASK := 2 | 4 | 16    # Player + NPC + PlacedProp
const ROTATE_STEP := deg_to_rad(15.0)
const ROTATE_STEP_COARSE := deg_to_rad(90.0)
## Held, the build ghost snaps to the piece's [member ItemData.placement_grid];
## otherwise it follows the aim point exactly ([method grid_snap_held]).
const GRID_SNAP_KEY := KEY_ALT
## Tests: snap as if [constant GRID_SNAP_KEY] were held.
static var force_grid_snap := false
## Ghosts are allowed to sink this far into a surface before it counts as a clash.
const OVERLAP_MARGIN := 0.04
## Ghost tints, drawn as a shared overlay over the piece's own materials.
enum GhostTint { OK, BAD, BASKET }
## How see-through a ghost is ([member GeometryInstance3D.transparency]).
const GHOST_ALPHA := 0.5
## Meta on a ghost mesh that keeps its own look under [method ghost_look].
const GHOST_KEEP_LOOK := &"ghost_keep_look"
## Overlay colours per [enum GhostTint]: valid, invalid, a basket piece
## (alpha at the silhouette; face-on it is a quarter of that). Alpha 0: no
## overlay, the piece's own look alone (basket pieces).
const GHOST_TINTS: Array[Color] = [
	Color(0.35, 0.95, 0.55, 0.1), Color(0.95, 0.3, 0.25, 0.22), Color(1.0, 1.0, 1.0, 0.0),
]
const GHOST_TINT_SHADER := preload("res://shaders/build_ghost_tint.gdshader")
## The footprint box (a ghost with no model) per [enum GhostTint].
const GHOST_BOX_TINTS: Array[Color] = [
	Color(0.35, 0.95, 0.55, 0.42), Color(0.95, 0.3, 0.25, 0.42), Color(1.0, 1.0, 1.0, 0.5),
]

## [method ghost_overlay] materials, built once and shared by every ghost.
static var _ghost_overlays: Array[Material] = []

@export var player_path: NodePath = ^".."

var destroy_mode: bool = false
var placement_valid: bool = false

var _player: Player
var _item: ItemData
var _ghost: Node3D
var _ghost_mesh: MeshInstance3D
var _ghost_exclude: Array[RID] = []
## [enum GhostTint] the ghost wears now (-1: none yet).
var _ghost_tint := -1
var _yaw: float = 0.0
var _target_transform: Transform3D = Transform3D.IDENTITY
var _is_local: bool = false
var _destroy_target: Node3D
## Destroy mode aimed at a cable span instead ({"a", "b"} link ends, or {}).
var _destroy_span: Dictionary = {}
var _mount_rack: Node
var _mount_index: int = -1
## True while the ghost comes from the prop in the hands, not the quick slot.
var _carried_mode := false
var _slot_item: ItemData
## Armed from build mode (B): placed with LMB.
var _build_item: ItemData
## Build mode's SHOP tab: the armed piece is not in the bag. Its ghost follows
## the same rules but LMB never places it; build mode puts it in the basket.
var _catalog := false
## Extra test the ghost must pass (build mode: the basket pieces it would
## overlap). Called with (item: ItemData, xform: Transform3D) -> bool blocked.
var block_check: Callable
## Build mode RMB: the placed prop being moved. Its ghost follows the aim and
## LMB puts it there ([method confirm_move]); here it hides meanwhile.
var _move_target: Node3D
## What [method begin_move] hid (the prop, what it holds) -> its old visibility.
var _move_hidden: Dictionary = {}
## The placed prop wearing the build mode outline ([method _update_aim_outline]).
var _outlined: Node3D
var _outline_color := Color(0, 0, 0, 0)

## Build mode aim outline: an inverted hull ([method outline_meshes])
## this many world metres thick, so it reads through the low-res view.
const OUTLINE_WIDTH := 0.025
const OUTLINE_AIM := Color(1, 1, 1, 0.9)


func _ready() -> void:
	_player = get_node_or_null(player_path) as Player
	set_process(false)


func set_local(value: bool) -> void:
	_is_local = value
	set_process(value)
	set_process_unhandled_input(value)
	if not value:
		_end_move()
		_set_outline(null, OUTLINE_AIM)
		_clear_ghost()


func is_previewing() -> bool:
	return _ghost != null and not destroy_mode


# --------------------------------------------------------------------------
# Selection
# --------------------------------------------------------------------------

func on_selection_changed(item: ItemData) -> void:
	if not _is_local:
		return
	_slot_item = item
	if _carried_mode or is_building():
		return
	_preview_item(_slot_preview_item())


## The quick slot item that shows a ghost outside build mode: the trap bomb
## ([member ItemData.place_anywhere]), or a mountable whose ghost only shows at
## a free socket. Furniture and grow-op gear show none (build mode places
## them). Nothing while the hands hold a prop (the slot item is hidden then).
func _slot_preview_item() -> ItemData:
	if _slot_item == null or _player == null:
		return null
	if _player.carry != null and (_player.carry.holds_hands_only() or _player.carry.is_dragging_body()):
		return null
	# Holstered (X): the hands are empty, so no ghost either.
	if _player.is_weapon_holstered():
		return null
	# Build mode arms its own pieces; the quick slot ghost stays out of it.
	if _player.is_store_building():
		return null
	# Food in the hand mounts like a held prop ([method _carried_item]): LMB
	# stays eat.
	if _slot_item.is_food():
		return null
	if BuildController.is_mountable(_slot_item.id):
		return _slot_item
	# Furniture and grow-op gear place from build mode only; the trap bomb is a
	# street trap and still aims its ghost straight from the quick slot.
	if _slot_item.is_placeable() and _slot_item.place_anywhere:
		return _slot_item
	return null


func is_carried_preview() -> bool:
	return _carried_mode and _item != null


# --------------------------------------------------------------------------
# Build mode (B) arms pieces here
# --------------------------------------------------------------------------

func is_building() -> bool:
	return _build_item != null and not destroy_mode


## Arms [param item] for placing: a paid kit in the bag, or the hands-only
## machine in the hands. [param catalog]: a piece build mode sells (SHOP tab),
## shown with the same rules but never placed from here.
func begin_build(item: ItemData, catalog: bool = false) -> void:
	if not _is_local or item == null or not item.is_placeable() or BuildController.is_mountable(item.id):
		return
	if not catalog and not can_build(item):
		UIManager.toast("Pay for it first.", UIManager.ToastKind.WARN, 1.6)
		return
	if destroy_mode:
		set_destroy_mode(false)
	_carried_mode = false
	_build_item = item
	_catalog = catalog
	_item = null
	_preview_item(item)


func cancel_build() -> void:
	# A move called off: the prop shows again where it stood.
	_end_move()
	if _build_item == null:
		return
	_build_item = null
	_catalog = false
	_item = null
	_preview_item(_slot_preview_item())


## The armed piece is a SHOP tab one (not in the bag).
func is_catalog_build() -> bool:
	return is_building() and _catalog


## The armed piece (null when nothing is armed).
func building_item() -> ItemData:
	return _build_item


## Where the ghost stands now (valid while [member placement_valid]).
func target_transform() -> Transform3D:
	return _target_transform


## True while [param item] can still be built: a paid unit in the bag, or the
## same paid machine in the hands.
func can_build(item: ItemData) -> bool:
	if item == null or _player == null:
		return false
	if _player.inventory != null and _player.inventory.paid_count(item.id) > 0:
		return true
	var held := _player.carry.holding as ItemPickup if _player.carry != null else null
	return held != null and is_instance_valid(held) and not held.is_hand_proxy() \
		and held.item_id == item.id and held.unpaid == ""


## The mountable item in the hands (printer, pan, food), if any. Food shown
## in the hand out of the quick slot ([method Player.slot_food]) counts: RMB /
## E puts one in an open microwave.
func _carried_item() -> ItemData:
	if _player == null or _player.carry == null or _player.carry.is_dragging_body():
		return null
	var item := _player.carry.holding_item()
	if not _player.carry.is_carrying():
		item = _player.slot_food()
	if item != null and BuildController.is_mountable(item.id):
		return item
	return null


func _sync_carried_source() -> void:
	if is_building():
		if _move_target != null:
			if not _move_target_ok():
				cancel_build()
		elif not _catalog and not can_build(_build_item):
			cancel_build()
		return
	var held := _carried_item()
	if held != null:
		if not _carried_mode or _item != held:
			_carried_mode = true
			_preview_item(held)
		return
	if _carried_mode:
		_carried_mode = false
		_preview_item(_slot_preview_item())
		return
	if destroy_mode:
		return
	var want := _slot_preview_item()
	if want != _item:
		_preview_item(want)


func _preview_item(item: ItemData) -> void:
	var mounting := item != null and BuildController.is_mountable(item.id)
	if item != null and (item.is_placeable() or mounting):
		if _item != item:
			_item = item
			_yaw = 0.0
			_build_ghost()
	else:
		_item = null
		_clear_ghost()
	preview_changed.emit(_item, placement_valid)


func _build_ghost() -> void:
	_clear_ghost()
	if _item == null:
		return
	var host := _fx_root()
	if host == null:
		return

	_ghost = Node3D.new()
	_ghost.name = "BuildGhost"
	_ghost.set_meta(&"build_ghost", true)
	host.add_child(_ghost)

	_ghost_mesh = MeshInstance3D.new()
	var box := BoxMesh.new()
	var size := _ghost_size()
	box.size = size
	_ghost_mesh.mesh = box
	_ghost_mesh.position.y = size.y * 0.5
	_ghost_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ghost.add_child(_ghost_mesh)

	# The piece's own model, see-through; the footprint box only stands in
	# when there is none.
	var preview := Placeholder.visual_for(_item) if _is_mounting() else Placeholder.placeable_visual_for(_item)
	if preview != null:
		preview.name = "Preview"
		# Marked before it enters the tree, so its own _ready knows it is a
		# look only (a sale shelf would ask the server for its stock).
		preview.set_meta(&"build_ghost", true)
		_ghost.add_child(preview)
		BuildController.neutralize_preview(preview)
		# Moving: the ghost shows what the piece holds (a pot's soil and plant).
		if _move_target != null and is_instance_valid(_move_target) \
				and _move_target.has_method(&"dress_move_ghost"):
			_move_target.call(&"dress_move_ghost", preview)
		_ghost_mesh.visible = false
	_ghost_tint = -1
	_tint_ghost(GhostTint.OK)

	_ghost_exclude = _collect_collision_rids(_ghost)
	# Moving: the prop's own body is not in the way of where it goes.
	if _move_target != null and is_instance_valid(_move_target):
		_ghost_exclude.append_array(_collect_collision_rids(_move_target))
		if WorldRuntime.current != null:
			for rider: Node3D in WorldRuntime.current.riders_of(_move_target):
				_ghost_exclude.append_array(_collect_collision_rids(rider))


## Retints the ghost, only when [param tint] changes.
func _tint_ghost(tint: GhostTint) -> void:
	if _ghost == null or tint == _ghost_tint:
		return
	_ghost_tint = tint
	if _ghost_mesh != null and _ghost_mesh.visible:
		_ghost_mesh.material_override = RetroStyle.ghost_material(GHOST_BOX_TINTS[tint])
	var preview := _ghost.get_node_or_null(^"Preview")
	if preview != null:
		BuildController.ghost_look(preview, tint)


## The shared overlay for [param tint] ([constant GHOST_TINTS]).
static func ghost_overlay(tint: GhostTint) -> Material:
	if _ghost_overlays.is_empty():
		for color: Color in GHOST_TINTS:
			if color.a <= 0.0:
				_ghost_overlays.append(null)
				continue
			var mat := ShaderMaterial.new()
			mat.shader = GHOST_TINT_SHADER
			mat.set_shader_parameter(&"tint", color)
			mat.render_priority = 1
			_ghost_overlays.append(mat)
	return _ghost_overlays[tint]


## The build ghost look on every mesh under [param root]: its own materials at
## [constant GHOST_ALPHA] see-through, under the shared [param tint] overlay.
## Nothing is duplicated, so a ghost costs no new material. Meshes tagged
## [constant GHOST_KEEP_LOOK] (a rack ghost's facing arrow) keep their own.
static func ghost_look(root: Node, tint: GhostTint) -> void:
	var overlay := ghost_overlay(tint)
	var nodes: Array[Node] = root.find_children("*", "GeometryInstance3D", true, false)
	if root is GeometryInstance3D:
		nodes.append(root)
	for node: Node in nodes:
		if String(node.name) == "FocusOutline" or node.has_meta(GHOST_KEEP_LOOK):
			continue
		var geo := node as GeometryInstance3D
		geo.transparency = GHOST_ALPHA
		geo.material_overlay = overlay


func _ghost_size() -> Vector3:
	if _is_mounting():
		return MoneyPrinterCatalog.printer_box(_item.id) if MoneyPrinterCatalog.is_printer(_item.id) else Placeholder.drop_box_size(_item)
	return _item.placement_size


func _is_mounting() -> bool:
	return _item != null and BuildController.is_mountable(_item.id)


## Slack on top of [constant MAX_REACH] for the server's mount check, so
## latency and a step back never turn a green ghost into a silent refusal.
const MOUNT_SLACK := 1.0


## One reach rule for every mount (rack shelf, burner, microwave): the
## preview only turns green, and the server only accepts, when the player's
## eye is this close to the socket.
static func in_mount_reach(player: Player, socket: Vector3) -> bool:
	return player != null and player.aim_origin().distance_to(socket) <= MAX_REACH + MOUNT_SLACK


## Items that snap onto a host's sockets instead of being built: printers on
## rack shelves, pans on stove burners, food in a microwave.
static func is_mountable(id: StringName) -> bool:
	return MoneyPrinterCatalog.is_printer(id) or KitchenCatalog.is_cookware(id) \
			or KitchenCatalog.goes_in_microwave(id)


## The rack, stove or microwave under the aim for the item being mounted.
func _mount_host_from(collider: Node) -> Node:
	if _item == null:
		return null
	if MoneyPrinterCatalog.is_printer(_item.id):
		return MoneyPrinterCatalog.rack_from_collider(collider)
	if KitchenCatalog.is_cookware(_item.id):
		return KitchenCatalog.stove_from_collider(collider)
	if KitchenCatalog.goes_in_microwave(_item.id):
		return KitchenCatalog.microwave_from_collider(collider)
	return null


func _clear_ghost() -> void:
	if _ghost != null:
		# Free the name at once: a new ghost built this frame is "BuildGhost" too.
		_ghost.name = "BuildGhostFreed"
		_ghost.queue_free()
		_ghost = null
		_ghost_mesh = null
	_ghost_exclude.clear()


func _fx_root() -> Node3D:
	if WorldRuntime.current == null:
		return null
	return BuildController.net_local(WorldRuntime.current.local_fx)


## The holder every build / drill / store ghost and the warm-up looks go
## under ([param host]'s "NetLocal" child, made once): it has a
## MultiplayerAPI of its own with no network (SceneTree.set_multiplayer), so
## a preview's _ready "ask the server for my state" RPC (inventories,
## storage volumes, stoves, shelves, whiteboards...) never leaves this peer.
## On a client those went to the host for a path it does not have: three
## engine errors per node per join (the warm-up's ~50 nodes) and per build
## mode pick.
static func net_local(host: Node3D) -> Node3D:
	if host == null or not host.is_inside_tree():
		return host
	var root := host.get_node_or_null(^"NetLocal") as Node3D
	if root != null:
		return root
	root = Node3D.new()
	root.name = "NetLocal"
	host.add_child(root)
	var tree := root.get_tree()
	var path := root.get_path()
	tree.set_multiplayer(MultiplayerAPI.create_default_interface(), path)
	root.tree_exiting.connect(func() -> void: tree.set_multiplayer(null, path), CONNECT_ONE_SHOT)
	return root


# --------------------------------------------------------------------------
# Input
# --------------------------------------------------------------------------

## Destroy mode is toggled from build mode only ([StoreBuildController]); X
## outside it is just the holster.
func _unhandled_input(event: InputEvent) -> void:
	if not _is_local or not UIManager.gameplay_has_focus():
		return
	if event.is_action_pressed(&"build_rotate") and is_previewing():
		rotate_step(1.0)
		get_viewport().set_input_as_handled()


## Turns the ghost one step around Y ([param direction] +1 / -1). Shift: 90 degrees.
func rotate_step(direction: float) -> void:
	var step := ROTATE_STEP_COARSE if Input.is_action_pressed(&"sprint") else ROTATE_STEP
	_yaw = wrapf(_yaw + step * signf(direction), -PI, PI)
	Sfx.play_ui(&"ui_hover", -20.0)


func set_destroy_mode(value: bool) -> void:
	if value and not _in_home():
		_home_denied("Destroy mode only works in your apartment.")
		return
	if destroy_mode == value:
		return
	destroy_mode = value
	if destroy_mode:
		_end_move()
		_build_item = null
		_item = null
		_clear_ghost()
	else:
		_clear_destroy_target()
		if _item != null:
			_build_ghost()
	# No toast: the build trim frame turns red and reads DESTROY MODE.


## Returns true when the build system consumed the click.
func handle_use() -> bool:
	if destroy_mode:
		_try_destroy()
		return true
	if is_building():
		if _move_target != null:
			confirm_move()
		elif not _catalog:
			confirm_placement()
		return true
	if _try_collect_printer():
		return true
	if _carried_mode:
		return false
	if _is_mounting():
		_try_mount()
		return true
	# The trap bomb in the quick slot: LMB places it from the bag.
	if _item != null and _item.is_placeable() and _ghost != null:
		confirm_placement()
		return true
	return false


## RMB with a mountable held (printer, pan, food). False when there is nowhere
## valid to put it, so the caller sets it down instead.
func handle_carried_place() -> bool:
	_sync_carried_source()
	if not _carried_mode or _item == null or destroy_mode:
		return false
	if _is_mounting():
		_update_mount_preview()
	if not placement_valid:
		return false
	if _is_mounting():
		_try_mount()
		return true
	confirm_placement()
	return true


func _update_mount_preview() -> void:
	_mount_rack = null
	_mount_index = -1
	placement_valid = false
	var hit := _raycast_surface()
	if hit.is_empty():
		if _ghost != null:
			_ghost.visible = false
		preview_changed.emit(_item, false)
		return
	var collider := hit.get("collider") as Node
	var point: Vector3 = hit.get("position", Vector3.ZERO)
	var rack := _mount_host_from(collider)
	if rack == null:
		rack = _nearby_mount_host(point)
	if rack == null or not rack.has_method("can_mount"):
		if _ghost != null:
			_ghost.visible = false
		preview_changed.emit(_item, false)
		return
	var index := MoneyPrinterCatalog.slot_index_from_collider(collider)
	if index < 0 or not bool(rack.call("can_mount", index, _item.id)):
		if rack.has_method("nearest_mount_slot"):
			index = int(rack.call("nearest_mount_slot", _item.id, point))
	if index < 0:
		if _ghost != null:
			_ghost.visible = false
		preview_changed.emit(_item, false)
		return
	var ok: bool = bool(rack.call("can_mount", index, _item.id))
	if ok and rack.has_method("slot_global_transform"):
		ok = in_mount_reach(_player, (rack.call("slot_global_transform", index) as Transform3D).origin)
	_mount_rack = rack
	_mount_index = index
	placement_valid = ok
	if _ghost != null:
		_ghost.visible = true
		if rack.has_method("slot_global_transform"):
			_ghost.global_transform = rack.call("slot_global_transform", index)
		_ghost.scale = Vector3.ONE
		if _ghost.get_node_or_null(^"Preview") == null:
			_fit_ghost_box(_ghost_size())
		_tint_ghost(GhostTint.OK if ok else GhostTint.BAD)
	preview_changed.emit(_item, ok)


func _fit_ghost_box(size: Vector3) -> void:
	if _ghost_mesh == null:
		return
	var box := _ghost_mesh.mesh as BoxMesh
	if box == null:
		box = BoxMesh.new()
		_ghost_mesh.mesh = box
	box.size = size
	_ghost_mesh.position.y = size.y * 0.5


func _try_mount() -> void:
	if _mount_rack == null or _mount_index < 0 or not placement_valid:
		_player.hand.play_deny()
		Sfx.play_ui(&"ui_error", -16.0)
		UIManager.toast("Needs a free spot.", UIManager.ToastKind.ERROR, 1.4)
		return
	if _mount_rack.has_method("request_mount"):
		_mount_rack.call("request_mount", _mount_index, _item.id)
	_player.hand.play_use()


## LMB on a mounted printer collects its cash (E takes it off into the
## hands, [method MoneyPrinter._on_interacted]). A drawn weapon keeps LMB.
func _try_collect_printer() -> bool:
	if _player == null or not CarryController.lmb_grabs(_player):
		return false
	var printer := _aimed_printer()
	if printer == null:
		return false
	var rack: Node = printer.get("rack") as Node
	var index := int(printer.get("slot_index"))
	if rack == null or not rack.has_method("request_collect"):
		return false
	rack.call("request_collect", index)
	_player.hand.play_use()
	return true


func _aimed_printer() -> Node:
	if _player == null:
		return null
	var space := get_world_3d().direct_space_state
	var from := _player.aim_origin()
	var to := from + _player.aim_direction() * MAX_REACH
	var params := PhysicsRayQueryParameters3D.create(from, to, PLACE_MASK)
	params.exclude = [_player.get_rid()]
	var hit := space.intersect_ray(params)
	var printer := MoneyPrinterCatalog.printer_from_collider(hit.get("collider") as Node) \
		if not hit.is_empty() else null
	if printer != null:
		return printer
	# The rack's frame (a shelf lip, a side) in front of the printer the E
	# focus is on: that printer wins, as the HUD's [LMB] Collect hint says
	# (the focus passed the interact line of sight, where a rack never hides
	# its own printers).
	var focus: Variant = _player.interaction.focused if _player.interaction != null else null
	if is_instance_valid(focus) and focus is Node:
		return MoneyPrinterCatalog.printer_from_collider(focus as Node)
	return null


# --------------------------------------------------------------------------
# Preview
# --------------------------------------------------------------------------

func _process(_delta: float) -> void:
	_sync_carried_source()
	if not UIManager.gameplay_has_focus():
		if _ghost != null:
			_ghost.visible = false
		_set_outline(null, OUTLINE_AIM)
		return
	if destroy_mode:
		if not _in_home():
			set_destroy_mode(false)
			return
		_update_destroy_target()
		_update_aim_outline()
		return
	_update_aim_outline()
	if _ghost == null or _player == null or _item == null:
		return
	if _is_mounting():
		_update_mount_preview()
		return

	var hit := _raycast_surface()
	if hit.is_empty():
		_ghost.visible = false
		placement_valid = false
		return

	_ghost.visible = true
	var point: Vector3 = hit["position"]
	var normal: Vector3 = hit["normal"]
	# Mounted pieces (the sprinkler frame) snap onto the host near the aim (a
	# grow light stand), at its mount pose; nowhere else.
	if _item.rim_of != &"":
		var rim := BuildController.rim_host(get_tree(), _item, point, hit.get("collider") as Node,
			STAND_SNAP, _move_target)
		if rim == null:
			_show_ghost_at(Transform3D(Basis(Vector3.UP, _yaw), point), [], false)
			return
		_show_ghost_at(rim.call(&"rim_pose", point) as Transform3D, BuildController.collision_rids(rim))
		return
	# Stands (the grow light) snap over a pot near the aim and straddle it;
	# a pot snaps under a grow light the same way.
	var host := BuildController.stand_host(get_tree(), _item, point, hit.get("collider") as Node,
		STAND_SNAP, _move_target)
	if host != null:
		_show_ghost_at(Transform3D(Basis(Vector3.UP, _yaw), host.global_position),
			BuildController.collision_rids(host))
		return
	var on_floor := normal.dot(Vector3.UP) > 0.6
	var on_wall := absf(normal.dot(Vector3.UP)) < 0.5
	var wall_ok := _item.allow_walls and on_wall
	# A wall-only trap bomb may go on the road on a marked convoy trap spot.
	if _item.wall_only and not (on_floor and MissionRunner.floor_trap_ok(_item, point)):
		on_floor = false
	if not on_floor and not wall_ok:
		_ghost.visible = false
		placement_valid = false
		return

	# The ghost sits right on the aim point; the grid is opt-in (Alt held).
	if BuildController.grid_snap_held() and _item.placement_grid > 0.0:
		point = BuildController.snap_to_surface(point, normal, _item.placement_grid)

	var basis := BuildController.basis_from_surface(normal, _yaw, _item.wall_forward_z)
	_show_ghost_at(Transform3D(basis, point), [],
		not _item.ground_only or BuildController.is_ground(hit.get("collider") as Node))


## Puts the ghost at [param xform] and tints it by whether it can go there.
## [param skip] leaves bodies out of the footprint check (the pot a stand
## straddles); [param surface_ok] false is a spot the item may not use.
func _show_ghost_at(xform: Transform3D, skip: Array[RID] = [], surface_ok: bool = true) -> void:
	_target_transform = xform
	_ghost.global_transform = _target_transform
	_ghost.scale = Vector3.ONE

	var at := BuildController.zone_point_for(_item, _target_transform)
	placement_valid = surface_ok and (_item.place_anywhere or _in_home(at)) \
		and _shelf_rule(at) == "" \
		and not _is_blocked(_target_transform, skip) \
		and not (block_check.is_valid() and bool(block_check.call(_item, _target_transform)))
	_tint_ghost(GhostTint.OK if placement_valid else GhostTint.BAD)
	preview_changed.emit(_item, placement_valid)


## The build ray (origin, -Z the way it looks): the player's camera without
## the head's own offset ([HeadMotion]: idle sway, bob, landing dip), which
## drifts a few mm all the time. A ghost right on the aim point holds still
## while the mouse does.
static func steady_aim(player: Player) -> Transform3D:
	var cam := player.camera
	var head := player.head
	var pivot := head.get_parent_node_3d() if head != null else null
	if cam == null or pivot == null or cam.get_parent() != head:
		return cam.global_transform if cam != null else player.global_transform
	return pivot.global_transform * cam.transform


## The player holds [constant GRID_SNAP_KEY]: build ghosts snap to their
## grid. Without it they follow the aim smoothly.
static func grid_snap_held() -> bool:
	return force_grid_snap or Input.is_key_pressed(GRID_SNAP_KEY)


## [param point] on a [param grid] in the plane of the surface (normal
## [param normal]); its depth along the normal is kept, so wall pieces stay flush.
static func snap_to_surface(point: Vector3, normal: Vector3, grid: float) -> Vector3:
	if normal.dot(Vector3.UP) > 0.6:
		point.x = roundf(point.x / grid) * grid
		point.z = roundf(point.z / grid) * grid
		return point
	var n := normal.normalized()
	var tangent := Vector3.UP.cross(n)
	if tangent.length_squared() < 0.001:
		tangent = Vector3.RIGHT.cross(n)
	tangent = tangent.normalized()
	var bitangent := n.cross(tangent).normalized()
	var u := roundf(point.dot(tangent) / grid) * grid
	var v := roundf(point.dot(bitangent) / grid) * grid
	var w := point.dot(n)
	return tangent * u + bitangent * v + n * w


## Y follows the surface normal so wall-mounted boxes sit flush.
## [param wall_forward_z] aims +Z at the player instead (hanging lights).
## Floor hits keep the old yaw-around-up behaviour.
static func basis_from_surface(normal: Vector3, yaw: float, wall_forward_z: bool = false) -> Basis:
	var n := normal.normalized()
	if n.dot(Vector3.UP) > 0.6:
		return Basis(Vector3.UP, yaw)
	if wall_forward_z:
		var z_axis := n
		var x_axis := Vector3.UP.cross(z_axis)
		if x_axis.length_squared() < 0.001:
			x_axis = Vector3.RIGHT.cross(z_axis)
		x_axis = x_axis.normalized()
		var y_axis := z_axis.cross(x_axis).normalized()
		return Basis(x_axis, y_axis, z_axis).rotated(z_axis, yaw)
	var up := n
	var ref := Vector3.UP
	if absf(up.dot(ref)) > 0.92:
		ref = Vector3.FORWARD
	var x_axis := ref.cross(up)
	if x_axis.length_squared() < 0.001:
		x_axis = Vector3.RIGHT.cross(up)
	x_axis = x_axis.normalized()
	var z_axis := x_axis.cross(up).normalized()
	return Basis(x_axis, up, z_axis).rotated(up, yaw)


func _raycast_surface() -> Dictionary:
	var space := get_world_3d().direct_space_state
	var eye := BuildController.steady_aim(_player)
	var from := eye.origin
	var to := from - eye.basis.z * MAX_REACH
	var params := PhysicsRayQueryParameters3D.create(from, to, PLACE_MASK)
	var skip: Array[RID] = [_player.get_rid()]
	skip.append_array(_ghost_exclude)
	if _player.carry != null and is_instance_valid(_player.carry.holding):
		skip.append_array(_collect_collision_rids(_player.carry.holding))
	params.exclude = skip
	return space.intersect_ray(params)


## When the ray hits the floor or a counter, still snap to a socket next to it.
func _nearby_mount_host(point: Vector3) -> Node:
	var group := &""
	if MoneyPrinterCatalog.is_printer(_item.id):
		group = MoneyPrinterCatalog.GROUP_RACK
	elif KitchenCatalog.is_cookware(_item.id):
		group = KitchenCatalog.GROUP_STOVE
	elif KitchenCatalog.goes_in_microwave(_item.id):
		group = KitchenCatalog.GROUP_MICROWAVE
	if group == &"":
		return null
	var best: Node = null
	var best_d := 1.6
	for node: Node in get_tree().get_nodes_in_group(group):
		if not node.has_method("nearest_mount_slot") or not node.has_method("slot_global_transform"):
			continue
		var index := int(node.call("nearest_mount_slot", _item.id, point))
		if index < 0:
			continue
		var at: Vector3 = (node.call("slot_global_transform", index) as Transform3D).origin
		var d := at.distance_to(point)
		if d < best_d:
			best_d = d
			best = node
	return best


## The player's own body counts, as on the server ([method _placement_issue]):
## a piece never goes down inside the one placing it.
func _is_blocked(xform: Transform3D, skip: Array[RID] = []) -> bool:
	var exclude := _ghost_exclude.duplicate()
	exclude.append_array(skip)
	return BuildController.is_footprint_blocked(
		get_world_3d(), _item, xform, RID(), exclude)


## How close (metres, across the floor) a stand's aim must come to a prop of
## its [member ItemData.stands_over] group to snap over it.
const STAND_SNAP := 0.75


## The placed prop of [param item]'s [member ItemData.stands_over] group that a
## stand aimed at [param point] goes over (or, the other way round, of its
## [member ItemData.sits_under] group that it goes under: a pot under a grow
## light): [param aimed] (the collider under the aim) when it is one, else the
## nearest within [param reach] across the floor. The server asks with a tiny
## reach: the client already sent the snapped spot.
static func stand_host(tree: SceneTree, item: ItemData, point: Vector3,
		aimed: Node = null, reach: float = STAND_SNAP, moving: Node = null) -> Node3D:
	if tree == null or item == null:
		return null
	var group := item.stands_over if item.stands_over != &"" else item.sits_under
	if group == &"":
		return null
	var node := aimed
	for i in 3:
		if node == null:
			break
		if node.is_in_group(group) and not node.has_meta(&"build_ghost") 				and not _stand_taken(tree, item, node as Node3D, moving):
			return node as Node3D
		node = node.get_parent()
	var best: Node3D = null
	var best_d := reach
	for candidate: Node in tree.get_nodes_in_group(group):
		var host := candidate as Node3D
		if host == null or host.has_meta(&"build_ghost") or host.is_queued_for_deletion() 				or _stand_taken(tree, item, host, moving):
			continue
		var gap := host.global_position - point
		if absf(gap.y) > 1.0:
			continue
		var flat := Vector2(gap.x, gap.z).length()
		if flat <= best_d:
			best_d = flat
			best = host
	return best


## [param host] already has its partner on its spot (a pot under a light that
## already covers one, a light over a pot that already has one): a second
## piece does not snap there. [param moving] (the piece being moved) does not count.
static func _stand_taken(tree: SceneTree, item: ItemData, host: Node3D, moving: Node = null) -> bool:
	if host == null:
		return true
	var host_item := ItemDB.get_item(StringName(host.get_meta(&"prop_item_id", &"")))
	if host_item == null:
		return false
	var partner := host_item.sits_under if item.stands_over != &"" else host_item.stands_over
	if partner == &"":
		return false
	for other: Node in tree.get_nodes_in_group(partner):
		var piece := other as Node3D
		if piece == null or piece == host or piece == moving or piece.has_meta(&"build_ghost") 				or piece.is_queued_for_deletion():
			continue
		var gap := piece.global_position - host.global_position
		if absf(gap.y) < 1.0 and Vector2(gap.x, gap.z).length() < 0.05:
			return true
	return false


## The placed prop of [param item]'s [member ItemData.rim_of] group a mounted
## piece aimed at [param point] goes on (the grow light a sprinkler frame
## mounts on): [param aimed] (the collider under the aim, or a parent) when it
## is one, else the nearest within [param reach] across the floor; never one
## that already has its piece ([method rim_taken]; [param moving] does not
## count) or turns it away (`takes_rim() -> bool`: a wall lamp). The server asks
## with the piece's own origin and [constant RIM_MATCH]: it must sit on that
## host's mount pose ([code]rim_pose[/code]).
static func rim_host(tree: SceneTree, item: ItemData, point: Vector3,
		aimed: Node = null, reach: float = STAND_SNAP, moving: Node = null) -> Node3D:
	if tree == null or item == null or item.rim_of == &"":
		return null
	var node := aimed
	for i in 3:
		if node == null:
			break
		if node.is_in_group(item.rim_of) and node.has_method(&"rim_pose") \
				and not node.has_meta(&"build_ghost") and _takes_rim(node) \
				and not rim_taken(tree, item, node as Node3D, moving):
			return node as Node3D
		node = node.get_parent()
	var best: Node3D = null
	var best_d := reach
	for candidate: Node in tree.get_nodes_in_group(item.rim_of):
		var host := candidate as Node3D
		if host == null:
			continue
		# Distance first: the taken check walks the riders, so only the few
		# hosts in reach pay it (the ghost asks every frame).
		var gap := host.global_position - point
		if absf(gap.y) > RIM_REACH_Y:
			continue
		var flat := Vector2(gap.x, gap.z).length()
		if flat > best_d:
			continue
		if not host.has_method(&"rim_pose") or host.has_meta(&"build_ghost") \
				or host.is_queued_for_deletion() or not _takes_rim(host) \
				or rim_taken(tree, item, host, moving):
			continue
		best_d = flat
		best = host
	return best


## How far (m) a mounted piece may stand from its host's mount pose and still
## count as on it (the server's check, a sprinkler frame finding its light).
const RIM_MATCH := 0.05
## How far above or below a host's origin the aim (or a mounted piece's own
## origin, up a grow light stand) may be.
const RIM_REACH_Y := 3.0


## [param host] takes mounted pieces (`takes_rim()`; a wall-hung grow lamp
## does not).
static func _takes_rim(host: Node) -> bool:
	return not host.has_method(&"takes_rim") or bool(host.call(&"takes_rim"))


## [param host] already has a piece of [param item] mounted (one sprinkler
## frame per light). [param moving] (the piece being moved) does not count.
static func rim_taken(tree: SceneTree, item: ItemData, host: Node3D, moving: Node = null) -> bool:
	if tree == null or host == null:
		return true
	for rider: Node in tree.get_nodes_in_group(WorldRuntime.RIDES_GROUP):
		if rider == moving or rider.has_meta(&"build_ghost") or rider.is_queued_for_deletion():
			continue
		if StringName(rider.get_meta(&"prop_item_id", &"")) != item.id:
			continue
		if rides_on(rider, host):
			return true
	return false


## [param rider] ([constant WorldRuntime.RIDES_GROUP]) rides on [param host]:
## its `ride_host()` is that host. A mounted piece ([member ItemData.rim_of])
## only rides a host whose mount pose it sits on (within [constant
## RIM_MATCH], the rule its `ride_host` keeps to), so one off [param host]'s
## pose is turned down without its own scan of every host: asking about one
## host costs one pose per rider, not one scan of the lights per rider.
static func rides_on(rider: Node, host: Node) -> bool:
	if rider == null or host == null or not rider.has_method(&"ride_host"):
		return false
	var body := rider as Node3D
	var item := ItemDB.get_item(StringName(rider.get_meta(&"prop_item_id", &"")))
	if body != null and body.is_inside_tree() and item != null and item.rim_of != &"" \
			and host.has_method(&"rim_pose") \
			and (host.call(&"rim_pose", body.global_position) as Transform3D).origin.distance_to(
				body.global_position) > RIM_MATCH:
		return false
	return rider.call(&"ride_host") == host


## True for the bare floor (World layer), not furniture or props on it. A rug
## ([method is_floor_cover]) counts as floor.
static func is_ground(collider: Node) -> bool:
	var body := collider as CollisionObject3D
	return body != null and ((body.collision_layer & 1) != 0 \
		and not body.is_in_group(PlacedProp.GROUP) or is_floor_cover(body))


## Server: [param xform] hangs [param item] on a wall: its out-of-wall axis
## (+Z with [member ItemData.wall_forward_z], else +Y) lies flat, as the
## ghost's wall hits do ([method basis_from_surface]), and a wall (or the side
## of a piece) faces it right behind its origin. A floor pose fails.
static func wall_pose(world: World3D, item: ItemData, xform: Transform3D) -> bool:
	var out := (xform.basis.z if item.wall_forward_z else xform.basis.y).normalized()
	if absf(out.y) >= 0.5:
		return false
	var query := PhysicsRayQueryParameters3D.create(xform.origin + out * WALL_PROBE,
		xform.origin - out * WALL_PROBE, PLACE_MASK)
	var hit := world.direct_space_state.intersect_ray(query)
	return not hit.is_empty() and (hit["normal"] as Vector3).dot(out) > 0.7


## How far in front of and behind a wall piece's origin [method wall_pose]
## looks for its wall (m).
const WALL_PROBE := 0.08


## Server: [param origin] stands on the floor (World layer right under it).
static func on_ground(world: World3D, origin: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(origin + Vector3.UP * 0.3,
		origin + Vector3.DOWN * 0.15, 1)
	return not world.direct_space_state.intersect_ray(query).is_empty()


static func collision_rids(root: Node) -> Array[RID]:
	return _collect_collision_rids(root)


## [method is_footprint_blocked]'s reused shape and query.
static var _footprint_box: BoxShape3D
static var _footprint_query: PhysicsShapeQueryParameters3D


## Shared by the client preview and the server validation.
static func is_footprint_blocked(world: World3D, item: ItemData, xform: Transform3D,
		exclude_rid: RID, extra_exclude: Array[RID] = []) -> bool:
	var space := world.direct_space_state
	# One box and query, reused: the build preview asks every rendered frame.
	if _footprint_query == null:
		_footprint_box = BoxShape3D.new()
		_footprint_query = PhysicsShapeQueryParameters3D.new()
		_footprint_query.shape = _footprint_box
		_footprint_query.collision_mask = OVERLAP_MASK
		_footprint_query.collide_with_areas = false
		_footprint_query.collide_with_bodies = true
	var box := _footprint_box
	box.size = (item.placement_size - Vector3.ONE * OVERLAP_MARGIN * 2.0).max(Vector3.ONE * 0.05)
	var query := _footprint_query
	# The shape's size changed: hand the query its RID again.
	query.shape = box
	var lifted := xform
	if item.wall_forward_z and absf(xform.basis.z.dot(Vector3.UP)) < 0.5:
		lifted.origin += xform.basis.z * (item.placement_size.z * 0.5)
	else:
		lifted.origin += xform.basis.y * (item.placement_size.y * 0.5)
	query.transform = lifted
	var skip: Array[RID] = []
	if exclude_rid.is_valid():
		skip.append(exclude_rid)
	skip.append_array(extra_exclude)
	query.exclude = skip

	# Floor covers (rugs) lie flat: only another rug blocks a rug, and a rug
	# never blocks anything else (a couch goes on it, a rug slides under one).
	var hits := space.intersect_shape(query, FLOOR_COVER_HITS)
	for hit: Dictionary in hits:
		if item.floor_cover == is_floor_cover(hit.get("collider") as Node):
			return true
	return false


## Shape hits [method is_footprint_blocked] sorts through for rugs.
const FLOOR_COVER_HITS := 16


## True for a placed floor cover ([member ItemData.floor_cover]: a rug).
static func is_floor_cover(collider: Node) -> bool:
	if collider == null or not collider.has_meta(&"prop_item_id"):
		return false
	var item := ItemDB.get_item(StringName(collider.get_meta(&"prop_item_id")))
	return item != null and item.floor_cover


## Turns a spawned prop into a visual-only ghost: no collision, no AI, no
## interactables, no groups. Must run after the node has entered the tree so
## _ready has already applied its gameplay collision layers.
static func neutralize_preview(root: Node) -> void:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child: Node in node.get_children():
			stack.append(child)
		if node is CollisionObject3D:
			var body := node as CollisionObject3D
			body.collision_layer = 0
			body.collision_mask = 0
			body.input_ray_pickable = false
			if body is Area3D:
				var area := body as Area3D
				area.monitoring = false
				area.monitorable = false
			if body is RigidBody3D:
				(body as RigidBody3D).freeze = true
		if node is CollisionShape3D:
			(node as CollisionShape3D).disabled = true
		if node is Interactable:
			var inter := node as Interactable
			inter.enabled = false
		if node is Light3D:
			(node as Light3D).visible = false
		if node is GeometryInstance3D:
			(node as GeometryInstance3D).cast_shadow =\
				GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for group in node.get_groups():
			match String(group):
				"placed_prop", "crafting_station", "interactable", "pickup", "player", "storage", "circuit", "money_printer", "money_printer_slot", "money_printer_rack", "store_shelf":
					node.remove_from_group(group)
		node.set_process(false)
		node.set_physics_process(false)
		node.set_process_input(false)
		node.set_process_unhandled_input(false)
	root.process_mode = Node.PROCESS_MODE_DISABLED
	root.set_meta(&"build_ghost", true)


## Where [method warm_ghost_looks] stands its pieces: far under the map.
const GHOST_WARM_AT := Vector3(0.0, -4000.0, 0.0)
## Frames the warm pieces stay in the scene after the last one went in.
const GHOST_WARM_HOLD := 30


## Every piece's ghost look (see-through, under the tint overlay) put in the
## scene once, far out of sight, during the session's prewarm. Those looks
## need render pipelines of their own, and the engine compiles a surface's
## pipelines on its worker threads when the surface enters the scene; the
## first ghost of a piece then waited for them in the frame it first drew
## (0.8-1.1 s on the dev PC with a cold Vulkan pipeline cache, the "stuck
## for a second" on a build mode click). One piece per frame. Not headless.
static func warm_ghost_looks(host: Node3D) -> void:
	if host == null or not host.is_inside_tree() or DisplayServer.get_name() == "headless":
		return
	var tree := host.get_tree()
	var holder := Node3D.new()
	holder.name = "GhostWarm"
	holder.set_meta(&"build_ghost", true)
	net_local(host).add_child(holder)
	holder.global_position = GHOST_WARM_AT
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	box.material_override = RetroStyle.ghost_material(GHOST_BOX_TINTS[GhostTint.BAD])
	holder.add_child(box)
	for item: ItemData in ghost_warm_items():
		await tree.process_frame
		if not is_instance_valid(holder):
			return
		var preview := Placeholder.visual_for(item) if is_mountable(item.id) \
			else Placeholder.placeable_visual_for(item)
		if preview == null:
			continue
		preview.set_meta(&"build_ghost", true)
		holder.add_child(preview)
		neutralize_preview(preview)
		ghost_look(preview, GhostTint.BAD)
	# The storage socket outline look rides along (same compile-ahead), in a
	# frame of its own.
	await tree.process_frame
	if not is_instance_valid(holder):
		return
	holder.add_child(StorageSocketBoxes.warm_instance())
	# Wall paint's coat pass too (the first preview in a session).
	holder.add_child(WallTint.warm_instance())
	# And a dented car body's (the first crash).
	holder.add_child(VehicleDents.warm_instance())
	# And the bits that fly off in that crash ([CrashDebris]).
	holder.add_child(CrashDebris.warm_instance())
	# And a gun's muzzle flash (the first shot of the session).
	holder.add_child(MuzzleFlash.warm_instance())
	for i in GHOST_WARM_HOLD:
		await tree.process_frame
	if is_instance_valid(holder):
		holder.queue_free()


## The items a build ghost can show, one per model scene: placeables with a
## model and the mountables (printers, cookware, microwave food).
static func ghost_warm_items() -> Array[ItemData]:
	var out: Array[ItemData] = []
	var seen := {}
	for id: StringName in ItemDB.items:
		var item := ItemDB.get_item(id)
		if item == null:
			continue
		var scene: PackedScene = null
		if is_mountable(id):
			scene = item.world_scene
		elif item.is_placeable():
			scene = item.placeable_scene
		if scene == null or seen.has(scene.resource_path):
			continue
		seen[scene.resource_path] = true
		out.append(item)
	return out


static func _collect_collision_rids(root: Node) -> Array[RID]:
	var rids: Array[RID] = []
	if root is CollisionObject3D:
		rids.append((root as CollisionObject3D).get_rid())
	for node: Node in root.find_children("*", "CollisionObject3D", true, false):
		rids.append((node as CollisionObject3D).get_rid())
	return rids


# --------------------------------------------------------------------------
# Placement
# --------------------------------------------------------------------------

func confirm_placement() -> void:
	if _item == null:
		return
	if not _item.place_anywhere and not _in_home(BuildController.zone_point_for(_item, _target_transform)):
		_player.hand.play_deny()
		Sfx.play_ui(&"ui_error", -16.0)
		_home_denied("You can only build in your apartment.")
		return
	if not placement_valid:
		_player.hand.play_deny()
		Sfx.play_ui(&"ui_error", -16.0)
		var why := _shelf_rule(BuildController.zone_point_for(_item, _target_transform))
		if why == "" and _item.rim_of != &"":
			why = RIM_TEXT
		UIManager.toast(why if why != "" else "Cannot place that here.", UIManager.ToastKind.ERROR, 1.4)
		return

	var xform := _target_transform
	if NetUtil.is_server(self):
		_server_place(_item.id, xform, _player.peer_id)
	else:
		_rpc_place.rpc_id(1, _item.id, xform)
	_player.hand.play_use()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_place(item_id: StringName, xform: Transform3D) -> void:
	if not multiplayer.is_server():
		return
	if multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	_server_place(item_id, xform, _player.peer_id)


func _server_place(item_id: StringName, xform: Transform3D, peer: int) -> Node:
	var item := ItemDB.get_item(item_id)
	if item == null or not item.is_placeable():
		return null
	var held := _player.carry.holding as ItemPickup if _player.carry != null else null
	# The kit box floating in the hands is the bag's unit, not a separate one.
	var from_hands := held != null and held.item_id == item_id and not held.is_hand_proxy()
	if from_hands and held.unpaid != "":
		_tell_denied(peer, "Pay for it first.")
		return null
	if not from_hands and _player.inventory.paid_count(item_id) <= 0:
		if _player.inventory.count_of(item_id) > 0:
			_tell_denied(peer, "Pay for it first.")
		return null
	if _player.global_position.distance_to(xform.origin) > MAX_REACH + 2.0:
		return null
	var why := _placement_issue(item, xform)
	if why != "":
		_tell_denied(peer, why)
		return null
	# The kit is used up below: never without room for the piece it becomes.
	if not WorldRuntime.has_spawn_room():
		_tell_denied(peer, WorldRuntime.SPAWN_FULL_TEXT)
		return null
	if from_hands:
		if not BuildController.consume_held(_player, item_id):
			return null
	elif not _player.inventory.remove_paid(item_id, 1):
		return null
	# A sale shelf moved in its shop comes back with what it sold and showed.
	return WorldRuntime.spawn_placed(item_id, xform, peer, -1, Stores.server_place_state(item_id, xform.origin))


## Why a sale shelf kit [param item_id] may not stand at [param at] (a
## [method zone_point_of]), "" when it may or it is no shelf. Sale shelves sell
## a shop's stock: only in one the crew owns, and moving one (a layout parked
## when it was taken down) never hits the cap. The ghost and the server ask.
static func shelf_issue(item_id: StringName, at: Vector3) -> String:
	if not StoreCatalog.is_shelf_item(item_id):
		return ""
	var shop := Stores.shop_at(at)
	if shop == &"" or not Stores.owned(shop):
		return "Sale shelves go in a shop the crew owns."
	if Stores.shelf_count(shop) >= StoreCatalog.MAX_SHELVES and not Stores.has_parked(shop, item_id):
		return "A shop holds %d sale shelves at most." % StoreCatalog.MAX_SHELVES
	return ""


## A mounted piece (the sprinkler frame) refused off a free grow light stand.
const RIM_TEXT := "Mount it on a grow light stand without one."


## Server: why [param item] may not stand at [param xform] for this player
## ("" when it may). The one rule set for placing from the bag and buying
## from build mode's SHOP tab: build zones, stands and floor-only, footprint.
## [param moving]: the placed prop being moved there ([method server_move]):
## its own body is left out of the footprint, and a sale shelf only moves
## within its shop ([method shelf_move_issue]).
func _placement_issue(item: ItemData, xform: Transform3D, moving: Node3D = null) -> String:
	var at := BuildController.zone_point_for(item, xform)
	if not item.place_anywhere and (not ApartmentZone.allows_at(at, _player) \
			or not ApartmentZone.contains_player(_player)):
		return "You can only build in your apartment."
	var shelf_why := BuildController.shelf_move_issue(moving, at) if moving != null \
		else BuildController.shelf_issue(item.id, at)
	if shelf_why != "":
		return shelf_why
	# A mounted piece (the sprinkler frame) only on a free grow light stand.
	var rim: Node3D = null
	if item.rim_of != &"":
		rim = BuildController.rim_host(get_tree(), item, xform.origin, null, 0.6, moving)
		if rim == null or (rim.call(&"rim_pose", xform.origin) as Transform3D).origin.distance_to(
				xform.origin) > BuildController.RIM_MATCH:
			return RIM_TEXT
	# A stand (grow light) goes over a pot, or on the bare floor.
	var host := BuildController.stand_host(get_tree(), item, xform.origin, null, 0.05, moving)
	if host == null and item.ground_only and not BuildController.on_ground(get_world_3d(), xform.origin):
		return "Floor only."
	if item.wall_only and not BuildController.wall_pose(get_world_3d(), item, xform) \
			and not MissionRunner.floor_trap_ok(item, xform.origin):
		return "Hang that on a wall."
	var skip: Array[RID] = []
	if host != null:
		skip = BuildController.collision_rids(host)
	if rim != null:
		skip.append_array(BuildController.collision_rids(rim))
	if moving != null:
		skip.append_array(BuildController.collision_rids(moving))
		# What rides on it (a light's sprinkler frame) moves with it.
		if WorldRuntime.current != null:
			for rider: Node3D in WorldRuntime.current.riders_of(moving):
				skip.append_array(BuildController.collision_rids(rider))
	if BuildController.is_footprint_blocked(get_world_3d(), item, xform, RID(), skip):
		return "Something is in the way."
	return ""


# --------------------------------------------------------------------------
# Build mode SHOP tab (homes): buy the basket and place it
# --------------------------------------------------------------------------

## PURCHASE in a home: [param places] rows are [item_id, Transform3D] from the
## basket. The host pays them from the player's own cash, the rest by card
## ([CardSellers], the furniture store's prices) and places every piece that still fits.
func request_buy_place(places: Array) -> void:
	if NetUtil.is_server(self):
		server_buy_place(places, _player.peer_id)
	else:
		_rpc_buy_place.rpc_id(1, places)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_buy_place(places: Array) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	server_buy_place(places, _player.peer_id)


## Server: "" when the basket was bought (pieces that no longer fit are left
## out and not charged), else why nothing was.
func server_buy_place(places: Array, peer: int) -> String:
	if _player == null or not ApartmentZone.contains_player(_player):
		return _deny_buy(peer, "Stand in your place to furnish it.")
	var stock := StoreBuildController.home_stock(&"all")
	var rows: Array = []
	var cost := 0
	var skipped := 0
	for raw: Variant in places:
		if typeof(raw) != TYPE_ARRAY or (raw as Array).size() < 2:
			continue
		var item_id := StringName((raw as Array)[0])
		var xform: Variant = (raw as Array)[1]
		var item := ItemDB.get_item(item_id)
		if item == null or typeof(xform) != TYPE_TRANSFORM3D or not stock.has(item_id):
			continue
		if _placement_issue(item, xform as Transform3D) != "":
			skipped += 1
			continue
		rows.append([item_id, xform])
		cost += StoreBuildController.home_price(item_id)
	if rows.is_empty():
		return _deny_buy(peer, "Nothing in the basket fits there any more." if skipped > 0 else "The basket is empty.")
	if not GameState.try_pay(cost, CardSellers.BUILD_SHOP, _player):
		return _deny_buy(peer, GameState.pay_refusal(cost, CardSellers.BUILD_SHOP, _player))
	for row: Array in rows:
		WorldRuntime.spawn_placed(StringName(row[0]), row[1] as Transform3D, peer)
	var text := Loc.plural("Bought %d piece (-%s).", "Bought %d pieces (-%s).", rows.size()) \
		% [rows.size(), GameState.format_money(cost)]
	if skipped > 0:
		text = Loc.plural("Bought %d piece (-%s). %d didn't fit and stayed in the shop.",
			"Bought %d pieces (-%s). %d didn't fit and stayed in the shop.", rows.size()) \
			% [rows.size(), GameState.format_money(cost), skipped]
	_tell(peer, text, UIManager.ToastKind.GOOD)
	return ""


func _deny_buy(peer: int, text: String) -> String:
	_tell_denied(peer, text)
	return text


# --------------------------------------------------------------------------
# Build mode PAINT (owned flats, buildings and garages; [WallTint])
# --------------------------------------------------------------------------

## LMB on a wall with a paint colour picked: the host paints the room behind
## the hit at [param point] (facing [param normal]) [param colour].
func request_paint(point: Vector3, normal: Vector3, colour: StringName) -> void:
	if NetUtil.is_server(self):
		server_paint(point, normal, colour, _player.peer_id)
	else:
		_rpc_paint.rpc_id(1, point, normal, String(colour))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_paint(point: Vector3, normal: Vector3, colour: String) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	server_paint(point, normal, StringName(colour), _player.peer_id)


## Server: "" when the room was painted, else why not (also a toast for
## [param peer]). The wall is found again here (a ray across the hit), must be
## the shell of a flat, building or garage the crew owns and this player may
## build in ([method WallTint.target_at]), within [constant WallTint.REACH].
## A colour costs [constant WallTint.PRICE], pocket cash first, the rest by
## card ([constant CardSellers.BUILD_SHOP]); the original look is free.
func server_paint(point: Vector3, normal: Vector3, colour: StringName, peer: int) -> String:
	if _player == null or not _player.is_inside_tree() or not WallTint.is_colour(colour):
		return _deny_buy(peer, "Pick a colour first.")
	if _player.global_position.distance_to(point) > WallTint.REACH:
		return _deny_buy(peer, "Get closer to the wall.")
	var n := normal.normalized()
	if n == Vector3.ZERO:
		return _deny_buy(peer, "Walls only.")
	var query := PhysicsRayQueryParameters3D.create(point + n * 0.3, point - n * 0.3, PLACE_MASK)
	query.exclude = [_player.get_rid()]
	var hit := _player.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return _deny_buy(peer, "Walls only.")
	var target := WallTint.target_at(hit["position"], hit["normal"], hit["collider"], _player, get_tree())
	if target.has("why"):
		return _deny_buy(peer, String(target["why"]))
	var key := String(target["key"])
	var was := GameState.wall_tint(key)
	if was == colour or (was == &"" and colour == WallTint.ORIGINAL):
		return _deny_buy(peer, "It's already that colour.")
	if colour != WallTint.ORIGINAL and not GameState.try_pay(WallTint.PRICE, CardSellers.BUILD_SHOP, _player):
		return _deny_buy(peer, GameState.pay_refusal(WallTint.PRICE, CardSellers.BUILD_SHOP, _player))
	GameState.set_wall_tint(key, colour)
	if colour == WallTint.ORIGINAL:
		_tell(peer, "Back to the original paint.", UIManager.ToastKind.GOOD)
	else:
		_tell(peer, "Room painted (-%s)." % GameState.format_money(WallTint.PRICE), UIManager.ToastKind.GOOD)
	return ""


## Server: use up one unit of the [ItemPickup] in [param player]'s hands.
static func consume_held(player: Player, item_id: StringName) -> bool:
	if player == null or player.carry == null:
		return false
	var held := player.carry.holding as ItemPickup
	if held == null or held.item_id != item_id:
		return false
	if held.count > 1:
		# Through the setter: a shelf pile drops a copy on every peer.
		held.server_set_count(held.count - 1)
		return true
	var body := player.carry.take_holding()
	if body != null:
		body.queue_free()
	return true


func _tell_denied(peer: int, text: String) -> void:
	_tell(peer, text, UIManager.ToastKind.ERROR)


## Server: a toast on [param peer]'s screen.
func _tell(peer: int, text: String, kind: int) -> void:
	if peer == NetUtil.SERVER_ID or multiplayer.multiplayer_peer == null:
		_show_toast(text, kind)
	else:
		_rpc_toast.rpc_id(peer, text, kind)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_toast(text: String, kind: int) -> void:
	if not NetUtil.from_server(self):
		return
	_show_toast(text, kind)


func _show_toast(text: String, kind: int) -> void:
	UIManager.toast(text, kind as UIManager.ToastKind, 1.6 if kind == UIManager.ToastKind.ERROR else 2.4)


func _home_denied(text: String) -> void:
	UIManager.toast(text, UIManager.ToastKind.WARN, 1.6)


func _in_home(point: Vector3 = Vector3.INF) -> bool:
	if _player == null:
		return false
	var at := point if point != Vector3.INF else _player.global_position + Vector3.UP * 0.9
	return ApartmentZone.allows_at(at, _player)


# --------------------------------------------------------------------------
# Destruction
# --------------------------------------------------------------------------

func _update_destroy_target() -> void:
	# A cable span in front of whatever else the aim hits is the piece to take.
	var span := CircuitNet.span_on_aim(get_world_3d(), _player.aim_origin(),
		_player.aim_direction(), MAX_REACH, [_player.get_rid()])
	if not span.is_empty():
		var inward := (_player.aim_origin() - (span["point"] as Vector3)).normalized() * CircuitNet.ZONE_PULL
		if not ApartmentZone.allows_at((span["point"] as Vector3) + inward, _player):
			span = {}
	if not span.is_empty():
		if _same_span(span, _destroy_span):
			return
		_clear_destroy_target()
		_destroy_span = {"a": span["a"], "b": span["b"]}
		CircuitNet.set_span_highlight(span["a"], span["b"], true)
		return
	var found := _placed_on_aim(16)
	if found == _destroy_target and _destroy_span.is_empty():
		return
	_clear_destroy_target()
	_destroy_target = found
	_set_target_highlight(true)


static func _same_span(x: Dictionary, y: Dictionary) -> bool:
	return not x.is_empty() and not y.is_empty() and x["a"] == y["a"] and x["b"] == y["b"]


## The cable span destroy mode would take off ({"a", "b"} or {}).
func destroy_span() -> Dictionary:
	return _destroy_span


## The placed prop (an item refund exists for it) under the crosshair in one of
## this player's build zones, or null. [param mask]: what the ray stops on.
func _placed_on_aim(mask: int) -> Node3D:
	var space := get_world_3d().direct_space_state
	var from := _player.aim_origin()
	var to := from + _player.aim_direction() * MAX_REACH
	var params := PhysicsRayQueryParameters3D.create(from, to, mask)
	params.exclude = [_player.get_rid()]
	var hit := space.intersect_ray(params)
	var body := _placed_from_hit(hit.get("collider") as Node3D) if not hit.is_empty() else null
	# A placed piece's use volume in front of that counts too: a grown plant
	# has no body, only its pot's use shape around it ([CanabisPot]). Volumes
	# just behind the first rank like the E aim does ([member
	# Interactable.interact_priority]): a sprinkler frame's bars inside a
	# grown plant's volume under its light are the frame.
	var area_q := PhysicsRayQueryParameters3D.create(from, to, InteractionController.INTERACTABLE_MASK)
	area_q.collide_with_areas = true
	area_q.collide_with_bodies = false
	var exclude: Array[RID] = []
	var first := INF
	var used: Node3D = null
	var used_at := Vector3.ZERO
	var rank := 0
	for i in AIM_AREA_TRIES:
		area_q.exclude = exclude
		var area_hit := space.intersect_ray(area_q)
		var area := area_hit.get("collider") as CollisionObject3D
		if area == null:
			break
		exclude.append(area.get_rid())
		var dist := from.distance_to(area_hit["position"])
		first = minf(first, dist)
		if dist > first + AIM_AREA_CLUSTER:
			break
		var piece := _placed_from_hit(area)
		if piece == null:
			# The nearest volume is no placed piece (a door): as before, the body.
			if used == null:
				break
			continue
		var priority := (area as Interactable).interact_priority if area is Interactable else 0
		if used == null or priority > rank:
			used = piece
			used_at = area_hit["position"]
			rank = priority
	if used != null and (hit.is_empty() \
			or from.distance_squared_to(used_at) < from.distance_squared_to(hit["position"])):
		return used
	return body


## [method _placed_on_aim]: the placed prop [param collider] belongs to, when
## it is one of this player's to build with; else null.
func _placed_from_hit(collider: Node3D) -> Node3D:
	if collider == null:
		return null
	var rack := MoneyPrinterCatalog.rack_from_collider(collider) as Node3D
	if rack != null:
		collider = rack
	else:
		collider = BuildController.placed_root(collider)
	if collider != null and collider.is_in_group(PlacedProp.GROUP) \
			and StringName(collider.get_meta(&"prop_item_id", &"")) != &"" \
			and ApartmentZone.allows_at(BuildController.zone_point(collider), _player):
		return collider
	return null


## Use volumes [method _placed_on_aim] looks through, and how far behind the
## first one another still ranks (as [InteractionController] clusters them).
const AIM_AREA_TRIES := 4
const AIM_AREA_CLUSTER := 0.55


## How far up its own Y a piece is tested against build zones.
const ZONE_LIFT := 0.1


## How far into the room a hung piece ([member ItemData.wall_forward_z] on a
## wall) is tested against build zones (m), as [constant CircuitNet.ZONE_PULL]
## does for cable clips: a hand-built place's zone (a garage's interior box)
## ends right on its inner wall faces, so the attach point on the wall sat on
## the box's edge and float noise refused whole walls. A wall's far side
## (the street, a hall, a neighbour) stays outside: the point is pulled into
## the room the piece faces.
const WALL_ZONE_IN := 0.25


## Where a placed prop is tested against build zones: a little above its
## origin, which stands on the floor (a shop zone's box starts at the floor, so
## the origin itself sits on its edge); a hung piece, [constant WALL_ZONE_IN]
## in front of its wall ([method zone_point_for]).
static func zone_point(prop: Node3D) -> Vector3:
	return zone_point_for(ItemDB.get_item(StringName(prop.get_meta(&"prop_item_id", &""))),
		prop.global_transform)


## [method zone_point_of] for [param item] at [param xform]: a piece hung on a
## wall with +Z out of it (posters, paintings, the wall cabinet) is tested
## [constant WALL_ZONE_IN] into the room it faces. The ghost, the host's
## placing check, move and destroy all ask here, so a piece that went up can
## be taken down again.
static func zone_point_for(item: ItemData, xform: Transform3D) -> Vector3:
	if item != null and item.wall_forward_z:
		var out := xform.basis.z.normalized()
		if absf(out.y) < 0.5:
			return xform.origin + out * WALL_ZONE_IN
	return zone_point_of(xform)


## The same point for a piece about to stand at [param xform] (the ghost, the
## server's placing check): the floor hit under the crosshair lies on a zone's
## bottom face or a hair under it (Save-Rite, some flats), so the origin itself
## fails the box test.
static func zone_point_of(xform: Transform3D) -> Vector3:
	return xform.origin + xform.basis.y.normalized() * ZONE_LIFT


## The placed prop [param collider] belongs to: itself, or the nearest of a
## few parents that is one (a sale shelf's `Body`). Else [param collider].
static func placed_root(collider: Node3D) -> Node3D:
	var node: Node = collider
	for i in 3:
		if node == null:
			break
		if node.is_in_group(PlacedProp.GROUP) and node.has_meta(&"prop_item_id") and node is Node3D:
			return node as Node3D
		node = node.get_parent()
	return collider


func _clear_destroy_target() -> void:
	_set_target_highlight(false)
	_destroy_target = null
	if not _destroy_span.is_empty():
		CircuitNet.set_span_highlight(_destroy_span["a"], _destroy_span["b"], false)
		_destroy_span = {}
	_set_outline(null, OUTLINE_AIM)


func _set_target_highlight(on: bool) -> void:
	if _destroy_target == null or not is_instance_valid(_destroy_target):
		return
	for node: Node in _destroy_target.find_children("*", "GeometryInstance3D", true, false):
		var mi := node as GeometryInstance3D
		mi.set_instance_shader_parameter(&"highlight", 1.0 if on else 0.0)
		mi.set_instance_shader_parameter(&"highlight_color", Color(1.0, 0.25, 0.2))


func _try_destroy() -> void:
	if not _destroy_span.is_empty():
		var a: NodePath = _destroy_span["a"]
		var b: NodePath = _destroy_span["b"]
		if NetUtil.is_server(self):
			_server_destroy_span(a, b, _player.peer_id)
		else:
			_rpc_destroy_span.rpc_id(1, a, b)
		_clear_destroy_target()
		return
	if _destroy_target == null or not is_instance_valid(_destroy_target):
		Sfx.play_ui(&"ui_error", -18.0)
		return
	var path := _destroy_target.get_path()
	if NetUtil.is_server(self):
		_server_destroy(path, _player.peer_id)
	else:
		_rpc_destroy.rpc_id(1, path)
	_clear_destroy_target()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_destroy(path: NodePath) -> void:
	if not multiplayer.is_server():
		return
	if multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	_server_destroy(path, _player.peer_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_destroy_span(a: NodePath, b: NodePath) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	_server_destroy_span(a, b, _player.peer_id)


## Server: one cable span off ([method CircuitNet.server_cut]), its wire back.
func _server_destroy_span(a: NodePath, b: NodePath, _peer: int) -> void:
	if not CircuitNet.server_cut(a, b, _player):
		return
	if multiplayer.multiplayer_peer == null:
		_destroy_fx()
	else:
		_destroy_fx.rpc()


## Server: [param target] is a placed prop this player may take down from
## where they stand (reach, their own build zone, an item to refund).
func _server_may_take(target: Node3D, peer: int, outside_text: String) -> bool:
	if target == null or not target.is_in_group(PlacedProp.GROUP):
		return false
	if _player.global_position.distance_to(target.global_position) > MAX_REACH + 2.0:
		return false
	if not ApartmentZone.contains_player(_player) \
			or not ApartmentZone.allows_at(BuildController.zone_point(target), _player):
		_tell_denied(peer, outside_text)
		return false
	# The crib's furniture stays put until Tino's opening call (his lockpicks).
	if Story.crib_build_locked(BuildController.zone_point(target), get_tree()):
		_tell_denied(peer, Story.CRIB_BUILD_LOCK_TEXT)
		return false
	return StringName(target.get_meta(&"prop_item_id", &"")) != &""


func _server_destroy(path: NodePath, peer: int) -> void:
	var target := get_node_or_null(path) as Node3D
	if not _server_may_take(target, peer, "Destroy mode only works in your apartment."):
		return
	var item_id: StringName = target.get_meta(&"prop_item_id", &"")
	var origin := target.global_position
	# A rack's printers drop loose as it comes down (and the kit may too): with
	# the prop spawner full they would be freed with it, so it stays up.
	if target is MoneyPrinterRack \
			and not WorldRuntime.has_spawn_room((target as MoneyPrinterRack).mounted_count() + 1):
		_tell_denied(peer, WorldRuntime.SPAWN_FULL_TEXT)
		return
	# A rack's printers keep their cash: it goes to the one taking it down.
	if target is MoneyPrinterRack:
		(target as MoneyPrinterRack).server_collect_all(_player)
	if target.has_method("spill_contents"):
		target.call("spill_contents")
	# Cables plugged into it come back to the one taking it down.
	CircuitNet.server_refund_links_of(target, peer)
	# A sprinkler frame on a grow light comes down with it (its pipes back too).
	for rider_id: StringName in _take_placed_riders(target, peer):
		if _player.inventory.add(rider_id, 1) > 0:
			WorldRuntime.spawn_pickup(rider_id, 1, origin + Vector3.UP, Vector3.ZERO)
	WorldRuntime.despawn_placed(target)
	if item_id != &"":
		var leftover := _player.inventory.add(item_id, 1)
		if leftover > 0:
			var refund := WorldRuntime.spawn_pickup(item_id, leftover, origin + Vector3.UP,
				Vector3.ZERO)
			# Hands-only machines come back into the hands when they are free.
			var data := ItemDB.get_item(item_id)
			if refund != null and data != null and data.is_carry_only() and _player.carry != null:
				_player.carry.server_hand(refund)
	if multiplayer.multiplayer_peer == null:
		_destroy_fx()
	else:
		_destroy_fx.rpc()


## Server: the placed props riding on [param target] ([constant
## WorldRuntime.RIDES_GROUP]: a light's sprinkler frame) come down with it: their
## pipes and wires back to [param peer], the pieces despawned. Returns their
## item ids, for the caller to hand back.
func _take_placed_riders(target: Node3D, peer: int) -> Array[StringName]:
	var out: Array[StringName] = []
	if WorldRuntime.current == null:
		return out
	for rider: Node3D in WorldRuntime.current.riders_of(target):
		if not rider.is_in_group(WorldRuntime.RIDES_GROUP):
			continue
		var rider_id := StringName(rider.get_meta(&"prop_item_id", &""))
		CircuitNet.server_refund_links_of(rider, peer)
		WorldRuntime.despawn_placed(rider)
		if rider_id != &"":
			out.append(rider_id)
	return out


@rpc("any_peer", "call_local", "reliable")
func _destroy_fx() -> void:
	if not NetUtil.from_server(self):
		return
	if _player == null:
		return
	Sfx.play_at(&"destroy", _player, -8.0)
	if _player.is_local:
		_player.head.add_trauma(0.18)


# --------------------------------------------------------------------------
# Moving (build mode RMB) and the aim outline
# --------------------------------------------------------------------------

## A placed prop is being moved ([method begin_move]).
func is_moving() -> bool:
	return _move_target != null


## The prop being moved, or null.
func moving_prop() -> Node3D:
	return _move_target


## Build mode aiming with nothing picked ([method StoreBuildController.aiming_free]),
## not destroying: the placed prop under the crosshair that RMB would move
## (walls block the aim), or null.
func move_target_on_aim() -> Node3D:
	if _player == null or destroy_mode or is_building() or _player.store_build == null \
			or not _player.store_build.aiming_free():
		return null
	return _placed_on_aim(1 | 16)


## Build mode RMB on [param target] (a placed prop in one of this player's
## build zones): it hides and its ghost follows the aim like a piece from the
## bag, starting the way it faces now. False when it cannot be moved.
func begin_move(target: Node3D) -> bool:
	if not _is_local or target == null or not is_instance_valid(target) or destroy_mode:
		return false
	var item := ItemDB.get_item(StringName(target.get_meta(&"prop_item_id", &"")))
	if item == null or not item.is_placeable() or BuildController.is_mountable(item.id):
		return false
	cancel_build()
	_set_outline(null, OUTLINE_AIM)
	_move_target = target
	_hide_for_move(true)
	_carried_mode = false
	_catalog = false
	_build_item = item
	_item = null
	_preview_item(item)
	var up := target.global_basis.y.normalized()
	if up.dot(Vector3.UP) > 0.6:
		_yaw = target.global_basis.orthonormalized().get_euler().y
	Sfx.play_ui(&"ui_click", -12.0)
	return true


## LMB while moving: the prop goes where the ghost stands (the host checks it
## again). A client shows it there at once; a refusal puts it back.
func confirm_move() -> void:
	var target := _move_target
	if target == null or not _move_target_ok():
		cancel_build()
		return
	var at := BuildController.zone_point_for(_item, _target_transform)
	if not placement_valid or not _in_home(at):
		_player.hand.play_deny()
		Sfx.play_ui(&"ui_error", -16.0)
		var why := _shelf_rule(at)
		UIManager.toast(why if why != "" else "Cannot place that here.", UIManager.ToastKind.ERROR, 1.4)
		return
	var xform := _target_transform
	var path := target.get_path()
	cancel_build()
	if NetUtil.is_server(self):
		server_move(path, xform, _player.peer_id)
	else:
		if WorldRuntime.current != null:
			WorldRuntime.current.apply_move(target, xform)
		_rpc_move.rpc_id(1, path, xform)
	_player.hand.play_use()
	Sfx.play_ui(&"place", -8.0)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_move(path: NodePath, xform: Transform3D) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	if server_move(path, xform, _player.peer_id):
		return
	# Refused: the mover already shows it at the new spot; put it back there.
	var target := get_node_or_null(path) as Node3D
	if target != null and WorldRuntime.current != null:
		WorldRuntime.current.resend_pose(target, _player.peer_id)


## Server: the placed prop at [param path] moves to [param xform] for this
## player: destroy mode's rules where it stands ([method _server_may_take]),
## the placing rules where it goes ([method _placement_issue]). Its state and
## everything it holds come along ([method WorldRuntime.move_placed]).
func server_move(path: NodePath, xform: Transform3D, peer: int) -> bool:
	var target := get_node_or_null(path) as Node3D
	if not _server_may_take(target, peer, "You can only move things in your own place."):
		return false
	if _player.global_position.distance_to(xform.origin) > MAX_REACH + 2.0:
		return false
	var item := ItemDB.get_item(StringName(target.get_meta(&"prop_item_id", &"")))
	if item == null:
		return false
	var why := _placement_issue(item, xform, target)
	if why != "":
		_tell_denied(peer, why)
		return false
	WorldRuntime.move_placed(target, xform)
	return true


## Why a sale shelf being moved may not stand at [param at] ("" when it may,
## or it is no shelf): it stays in the shop it stands in, so it never counts
## twice against the cap.
static func shelf_move_issue(target: Node3D, at: Vector3) -> String:
	if target == null or not StoreCatalog.is_shelf_item(StringName(target.get_meta(&"prop_item_id", &""))):
		return ""
	var from := Stores.shop_at(BuildController.zone_point(target))
	if from == &"" or Stores.shop_at(at) != from:
		return "Sale shelves move within their own shop."
	return ""


## The sale shelf rule for the ghost at [param at]: placing or moving.
func _shelf_rule(at: Vector3) -> String:
	if _move_target != null and is_instance_valid(_move_target):
		return BuildController.shelf_move_issue(_move_target, at)
	return BuildController.shelf_issue(_item.id, at) if _item != null else ""


func _move_target_ok() -> bool:
	return _move_target != null and is_instance_valid(_move_target) and _move_target.is_inside_tree() \
		and not _move_target.is_queued_for_deletion() and _move_target.is_in_group(PlacedProp.GROUP)


## The move is over: the prop (and what it holds) shows again.
func _end_move() -> void:
	if _move_target == null and _move_hidden.is_empty():
		return
	_hide_for_move(false)
	_move_target = null


## While moving, the prop and what rides on it hide here (the ghost stands in).
func _hide_for_move(on: bool) -> void:
	if not on:
		for node: Variant in _move_hidden:
			if is_instance_valid(node):
				(node as Node3D).visible = bool(_move_hidden[node])
		_move_hidden.clear()
		return
	_move_hidden.clear()
	if _move_target == null:
		return
	var nodes: Array[Node3D] = [_move_target]
	for volume: Node in _move_target.find_children("*", "StorageVolume", true, false):
		for body: Variant in (volume as StorageVolume).stored_bodies():
			if body is Node3D:
				nodes.append(body as Node3D)
	if WorldRuntime.current != null:
		nodes.append_array(WorldRuntime.current.riders_of(_move_target))
	for node: Node3D in nodes:
		_move_hidden[node] = node.visible
		node.visible = false


## One outline at a time: the placed prop under the crosshair while build
## mode aims (white), the one destroy mode would take (red). Nothing while a
## piece is armed or moving, or with the panel open.
func _update_aim_outline() -> void:
	var want: Node3D = null
	var color := OUTLINE_AIM
	if destroy_mode:
		want = _destroy_target
		color = BuildModeFrame.DESTROY_COLOR
	else:
		want = move_target_on_aim()
	_set_outline(want, color)


## The prop wearing the build outline, or null.
func outlined_prop() -> Node3D:
	return _outlined if _outlined != null and is_instance_valid(_outlined) else null


func _set_outline(node: Node3D, color: Color) -> void:
	if node == _outlined and color == _outline_color:
		return
	# Headless (smoke, probes): track the target, draw nothing (the dummy
	# renderer errors on every StandardMaterial3D overlay).
	if _headless():
		_outlined = node
		_outline_color = color
		return
	if _outlined != null and is_instance_valid(_outlined):
		outline_meshes(_outlined, Color(0, 0, 0, 0))
	_outlined = node
	_outline_color = color
	if node != null and is_instance_valid(node):
		outline_meshes(node, color, OUTLINE_WIDTH)


## Inverted hull on every visible mesh of [param holder]: its back faces pushed
## out along the normals by [param width] (world metres, whatever the mesh's
## scale), unshaded. A clear colour takes it off.
static func outline_meshes(holder: Node3D, color: Color, width: float = OUTLINE_WIDTH) -> void:
	for node: Node in holder.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.visible:
			continue
		if color.a <= 0.0:
			mi.material_overlay = null
			continue
		var mat := mi.material_overlay as StandardMaterial3D
		if mat == null:
			mat = StandardMaterial3D.new()
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.cull_mode = BaseMaterial3D.CULL_FRONT
			mat.grow = true
			var scale := mi.global_transform.basis.get_scale()
			mat.grow_amount = width / maxf((scale.x + scale.y + scale.z) / 3.0, 0.0001)
			mi.material_overlay = mat
		mat.albedo_color = color


static func _headless() -> bool:
	return RenderingServer.get_current_rendering_method() == "dummy"


# --------------------------------------------------------------------------
# Quick pick-up (RMB on small gear, outside build mode)
# --------------------------------------------------------------------------

## The placed [member ItemData.quick_pickup] prop under the crosshair that RMB
## would put back in the bag, or null. Walls block the aim.
func quick_pickup_target() -> Node3D:
	if _player == null or destroy_mode or is_building() or _player.is_store_building():
		return null
	var found := _placed_on_aim(1 | 16)
	if found == null:
		return null
	var item := ItemDB.get_item(StringName(found.get_meta(&"prop_item_id", &"")))
	return found if item != null and item.quick_pickup else null


## A loose [member ItemData.quick_pickup] pickup under the crosshair (the
## water can set down), which RMB pockets like E does. Null otherwise.
func quick_pocket_target() -> ItemPickup:
	if _player == null or _player.interaction == null:
		return null
	var focused: Interactable = _player.interaction.focused
	if focused == null or not is_instance_valid(focused):
		return null
	var pickup := focused.get_parent() as ItemPickup
	if pickup == null or pickup.is_hand_proxy() or not pickup.can_pocket():
		return null
	var item := ItemDB.get_item(pickup.item_id)
	return pickup if item != null and item.quick_pickup else null


## RMB with nothing in the hands: pick up the small gear under the crosshair.
## False when there is none, so RMB goes on to whatever else it does.
func try_quick_pickup() -> bool:
	if not _is_local or _player == null:
		return false
	var target := quick_pickup_target()
	if target != null:
		if NetUtil.is_server(self):
			server_quick_pickup(target.get_path(), _player.peer_id)
		else:
			_rpc_quick_pickup.rpc_id(1, target.get_path())
		return true
	if quick_pocket_target() != null:
		_player.interaction.try_interact()
		return true
	return false


@rpc("any_peer", "call_remote", "reliable")
func _rpc_quick_pickup(path: NodePath) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	server_quick_pickup(path, _player.peer_id)


## Server: the quick-pickup prop at [param path] goes back into the bag, same
## ownership rules as destroy mode. A prop can refuse with a hint
## (`quick_pickup_block() -> String`: a pot with a plant, a loaded rack) and
## hand back what it holds (`quick_pickup_refund() -> Dictionary`: the soil).
## Nothing happens when the bag has no room. True when it was picked up.
func server_quick_pickup(path: NodePath, peer: int) -> bool:
	var target := get_node_or_null(path) as Node3D
	if not _server_may_take(target, peer, "You can only pick that up in your own place."):
		return false
	var item_id := StringName(target.get_meta(&"prop_item_id", &""))
	var item := ItemDB.get_item(item_id)
	if item == null or not item.quick_pickup:
		return false
	if target.has_method("quick_pickup_block"):
		var why := String(target.call("quick_pickup_block"))
		if why != "":
			_tell(peer, why, UIManager.ToastKind.WARN)
			return false
	var back := {item_id: 1}
	if target.has_method("quick_pickup_refund"):
		var extra: Dictionary = target.call("quick_pickup_refund")
		for id: Variant in extra:
			back[StringName(id)] = int(back.get(StringName(id), 0)) + int(extra[id])
	# A sprinkler frame on the light goes in the bag with it.
	if WorldRuntime.current != null:
		for rider: Node3D in WorldRuntime.current.riders_of(target):
			var rider_id := StringName(rider.get_meta(&"prop_item_id", &""))
			if rider.is_in_group(WorldRuntime.RIDES_GROUP) and rider_id != &"":
				back[rider_id] = int(back.get(rider_id, 0)) + 1
	if not _player.inventory.can_fit_all(back):
		_tell(peer, "Pockets full.", UIManager.ToastKind.WARN)
		return false
	CircuitNet.server_refund_links_of(target, peer)
	_take_placed_riders(target, peer)
	WorldRuntime.despawn_placed(target)
	for id: StringName in back:
		_player.inventory.add(id, int(back[id]), {}, true)
	return true
