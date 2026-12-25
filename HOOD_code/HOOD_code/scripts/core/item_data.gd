@tool
@icon("res://icon.svg")
class_name ItemData
extends Resource

## Definition of a single item type. One .tres file per item lives in
## res://resources/items/. Everything visual has a procedural fallback, so you
## can drop in your own icon / model at any time by filling the optional fields.

enum Category { MATERIAL, COMPONENT, FOOD, TOOL, PLACEABLE, VALUABLE, WEAPON, ARMOR }
## RIDE: LMB steps on and off it (the skateboard, [SkateController]). Values
## are saved in the item .tres files: append, never reorder. TOGGLE was the
## removed flashlight's; nothing uses it now (kept so the numbers stay).
enum UseAction { NONE, CONSUME, PLACE, SWING, TOGGLE, SHOOT, SMOKE, EQUIP, THROW, RIDE }
## Values are saved and sent in worn strings ("slot:item"): append, never reorder.
## LEGS holds pants, BOOTS footwear; GLOVES, GLASSES and MASK came with the
## second clothing set (the Robber Mask moved from HEAD to MASK).
enum ArmorSlot { NONE, HEAD, BODY, LEGS, BOOTS, CHEST, LEGS_ARMOR, GLOVES, GLASSES, MASK }

## Order shown on the Character tab (head to toe, armour last).
const WORN_SLOTS: Array[int] = [
	ArmorSlot.HEAD, ArmorSlot.MASK, ArmorSlot.GLASSES, ArmorSlot.BODY,
	ArmorSlot.GLOVES, ArmorSlot.LEGS, ArmorSlot.BOOTS, ArmorSlot.CHEST,
	ArmorSlot.LEGS_ARMOR,
]
enum WeaponKind { NONE, MELEE, GUN }
enum IconShape { SQUARE, CIRCLE, TRIANGLE, DIAMOND, BAR, RING, BOTTLE, CAN, SPARK }
enum MeshKind { BOX, PLATE, ROD, CYLINDER, WEDGE, SPHERE, CAN, BOTTLE }

@export_group("Identity")
## Unique string key. Used by networking, save files and recipes.
@export var id: StringName = &""
@export var display_name: String = "Item"
@export_multiline var description: String = ""
@export var category: Category = Category.MATERIAL

@export_group("Stacking & Economy")
@export_range(1, 10000) var max_stack: int = 20
## Sell price per unit, in $.
@export var sell_value: int = 1
## Fixed store price per unit, in $, the same at every vendor (no markup).
## 0 = twice [member sell_value] ([method Npc.shop_price]).
@export var buy_price: int = 0
## Item stays hidden from crafting/shops until the player reaches this debt tier.
@export_range(0, 10) var unlock_tier: int = 0
## Police seize this on death. Guns, ammo, and printers also count automatically.
@export var illegal: bool = false
## Hands-only: the world pickup can be held with LMB but never goes into the
## bag (money printers, money bags). Everything else is E to pocket.
@export var carry_only: bool = false
## Too big for a drawer (the jerry cans): shelves, cabinets, fridges and trunks
## still take it. Kits and hands-only items never fit one anyway
## ([method fits_drawer]).
@export var bulky: bool = false
## Loose, it is the one kit box ([constant Placeholder.KIT_BOX], icon printed
## on it) like a furniture kit: on the floor, on shelves, in storage, never in
## a drawer. For pocket items whose model is far bigger than a storage socket
## (the heist drill's rig); the hands keep the real model. Smoke
## `_test_oversize_box` fails any item over [constant Placeholder.OVERSIZE]
## without it.
@export var boxed: bool = false

@export_group("Visuals - optional overrides")
## Leave empty to use a generated placeholder icon.
## Items with a real GLB bake an isometric PNG into assets/UI/Item_Icons.
@export var icon: Texture2D
## Leave empty to use a generated placeholder mesh.
@export var world_scene: PackedScene
## Model shown in the player's hand. Falls back to the placeholder mesh.
@export var hand_scene: PackedScene
## Multiplier on the held model. `(1, 1, 1)` is the scene as authored.
@export var hand_scale: Vector3 = Vector3.ONE
## Metres added to the held model in the hand. `(0, 0, 0)` keeps the authored pose.
@export var hand_offset: Vector3 = Vector3.ZERO
## Third person only (the full body's `HandSocket/Grip`, what other players
## see; the first-person hand ignores these). Metres in grip space, applied
## to the [member world_scene] model after [member hand_offset].
@export var tp_hold_offset: Vector3 = Vector3.ZERO
## Third person only: degrees (Godot's YXZ order) in grip space. At the idle
## pose the grip's +Z runs down the fingers, +Y forward and +X across the
## palm toward the body.
@export var tp_hold_rotation: Vector3 = Vector3.ZERO
## Third person only: multiplier on the held [member world_scene] model, in
## the model's own axes. `(1, 1, 1)` is the world size.
@export var tp_hold_scale: Vector3 = Vector3.ONE

@export_group("Visuals - placeholder generation")
@export var tint: Color = Color(0.6, 0.62, 0.65)
@export var icon_shape: IconShape = IconShape.SQUARE
@export var mesh_kind: MeshKind = MeshKind.BOX
@export var mesh_size: Vector3 = Vector3(0.22, 0.22, 0.22)

@export_group("Usage")
@export var use_action: UseAction = UseAction.NONE
## For CONSUME items.
@export var hunger_restore: float = 0.0
## Food and drinks: health one bite or sip gives back (raw meat that
## [member makes_sick] never heals). Meals give the most, snacks less,
## drinks a little ([method restore_line] writes it in the tooltip).
@export var health_restore: float = 0.0
## Sipped, not eaten (prompt says Drink). Drinks restore less hunger than food.
@export var drink: bool = false
@export var money_on_use: int = 0
## RIDE items: how the board rides and where its wheels and deck are (empty:
## the street deck, [method SkateBoardStats.street]).
@export var board: SkateBoardStats

@export_group("Cooking")
## Item this becomes after [member cook_seconds] in a hot pan or pot. Empty
## means it does not cook (it still darkens a little).
@export var cook_into: StringName = &""
@export_range(1.0, 600.0, 0.5) var cook_seconds: float = 20.0
## How browned the model is drawn: 0 raw, 1 charcoal. Cooked items start here.
@export_range(0.0, 1.0, 0.01) var cook_shade: float = 0.0
## Raw meat: eating it like this makes the player sick (poisoned screen,
## a slow stagger and a vomit) instead of feeding them properly.
@export var makes_sick: bool = false
## Item this becomes after a full microwave run. Empty keeps it as it is.
@export var microwave_into: StringName = &""

@export_group("Lockpick")
## 0 = not a pick. Higher tier is used first when several picks are in the bag.
@export_range(0, 3) var lockpick_tier: int = 0
@export_range(1, 16) var lockpick_car_hits: int = 6
@export_range(1, 16) var lockpick_atm_hits: int = 6
@export_range(1, 16) var lockpick_door_hits: int = 6
## Held drill snaps onto [DrillSocket] volumes (warehouse doors, later safes).
## Not a lockpick: cars and ATMs ignore this.
@export var is_drill: bool = false
## Jobs a drill can finish before it burns out. Fresh drills start at this.
@export_range(1, 8) var drill_jobs: int = 2

@export_group("Weapon")
@export var weapon_kind: WeaponKind = WeaponKind.NONE
@export_range(0.0, 200.0, 0.5) var damage: float = 0.0
@export_range(0.4, 80.0, 0.05) var attack_range: float = 2.0
@export_range(0.05, 4.0, 0.01) var attack_cooldown: float = 0.45
@export_range(0.0, 40.0, 0.1) var knockback: float = 4.0
## Dismemberment: the chance (0-1) a killing blow from this weapon takes off
## the limb it hit ([Dismember]). 0 = never (fists, pistols, blunt things).
@export_range(0.0, 1.0, 0.05) var dismember: float = 0.0
## Metres. Full [member dismember] up to half of this, none past it
## (a shotgun up close). 0 = at any range.
@export_range(0.0, 80.0, 0.5) var dismember_range: float = 0.0
## Consumed from inventory per gun shot. Empty for melee.
@export var ammo_item_id: StringName = &""
@export_range(0, 8) var ammo_per_shot: int = 1
## 0 = spend reserve ammo per shot. Above 0, shots spend the magazine; R reloads.
@export_range(0, 40) var magazine_size: int = 0
## Shotgun-style cone. Pistols stay at 1.
@export_range(1, 16) var pellet_count: int = 1
## Cone half-angle: rounds land evenly over a disc this many degrees off the
## crosshair ([method CombatController.spread_dir]). Shotgun 1.06 = a 40 in
## pattern at 30 yd.
@export_range(0.0, 30.0, 0.01) var spread_degrees: float = 0.0
## Metres per second. Melee ignores this. Throwables use it as toss speed.
@export_range(0.0, 120.0, 1.0) var projectile_speed: float = 0.0
## Keeps firing while LMB is held, at [member attack_cooldown].
@export var automatic: bool = false
## Held in both hands: third-person bodies use the shotgun hold and fire pose.
@export var long_gun: bool = false
## [code]Sfx[/code] id played on the gun the moment a reload starts, heard by
## every peer ("" = silent).
@export var reload_sound: StringName = &""

@export_group("Explosive")
## Blast radius in metres. Only read when [member use_action] is THROW.
@export_range(0.0, 30.0, 0.1) var blast_radius: float = 0.0
## Seconds from leaving the hand to the blast.
@export_range(0.2, 12.0, 0.1) var fuse_seconds: float = 3.0

@export_group("Garbage Grinder")
## Thrown into the map grinder hopper, this item is eaten and spat out as scrap.
@export var is_scrappable: bool = false
## Existing item id spawned after a grind. Empty means the grinder ignores it.
@export var scrap_output_id: StringName = &""
@export_range(1, 20) var scrap_output_count: int = 1

@export_group("Armor")
## NONE = not clothing. Each slot holds one piece.
@export var armor_slot: ArmorSlot = ArmorSlot.NONE
## Fraction of hit damage ignored while this piece is worn. 0.1 = 10%.
@export_range(0.0, 0.95, 0.01) var damage_reduction: float = 0.0
## Damage this piece soaks up before it breaks (0 = never wears). Each hit
## takes what the piece absorbed (hit x [member damage_reduction]), so a vest
## at 10% and 50 lasts about 21 police shots (24 dmg). The remaining share
## rides on the bag slot / worn slot / pickup as "dur" (0-1).
@export_range(0.0, 1000.0, 1.0) var max_durability: float = 0.0
## Bone on BaseCharacterPSX. Empty uses the slot (head / body).
@export var armor_bone: StringName = &""
## Mesh worn on the character. Authored in the same space as the body rig.
@export var armor_scene: PackedScene

@export_group("Placement")
## Scene spawned by the build system. Empty = generated placeholder prop.
@export var placeable_scene: PackedScene
## Footprint used for the build ghost and its collision check.
@export var placement_size: Vector3 = Vector3(0.8, 0.8, 0.8)
## Grid step in metres the build ghost snaps to while Alt is held
## ([method BuildController.grid_snap_held]); otherwise it follows the aim.
## 0: no grid for this item.
@export var placement_grid: float = 0.25
## When true, the ghost will also stick to walls. Default alignment is Y out
## of the wall (boxes, sockets). Flip [member wall_forward_z] for fixtures
## whose front is +Z.
@export var allow_walls: bool = false
## Wall mounts use +Z as the out-of-wall axis (towards the player) instead of +Y.
@export var wall_forward_z: bool = false
## Only on walls (a wall cabinet): floors read as an invalid spot.
@export var wall_only: bool = false
## Placeable anywhere, not just inside the crew's build zones (trap bombs).
@export var place_anywhere: bool = false
## Floor only, never on top of other furniture or props (the grow light stand).
## A snap onto [member stands_over] still counts.
@export var ground_only: bool = false
## Lies flat on the floor (rugs, mats): furniture stands on it and it slides
## under furniture; only other floor covers block it, and it never blocks
## anything else ([method BuildController.is_footprint_blocked]).
@export var floor_cover: bool = false
## Group of placed props this one stands over (its legs straddle them): near
## one, the ghost snaps onto its origin and ignores it in the footprint check.
## The grow light uses `canabis_pot`.
@export var stands_over: StringName = &""
## The other way round: group of placed stands this one goes under (the grow
## pot uses `canabis_light`): near one, the ghost snaps to the stand's origin
## and ignores it in the footprint check.
@export var sits_under: StringName = &""
## Group of placed props this one mounts on (the sprinkler frame uses
## `canabis_light`): the ghost snaps to the host's mount pose (its
## `rim_pose(aim)`; a host with `takes_rim() == false` refuses), one per host.
## It rides along when its host moves in build mode and comes back with it
## when the host is taken down ([method BuildController.rim_host]).
@export var rim_of: StringName = &""
## Held in the hand like a grenade while its build ghost aims (trap bombs):
## first person shows [member hand_scene], other players see
## [member world_scene] on the grip. Furniture kits leave it off and show
## only the ghost.
@export var held_while_placing: bool = false
## Small gear (grow pots, lamps, splitters...): outside build mode RMB on a
## placed one in your own build zone puts it straight back in the bag, no
## destroy mode needed ([method BuildController.try_quick_pickup]). A loose
## pickup of it pockets with RMB as well as E.
@export var quick_pickup: bool = false


func can_scrap() -> bool:
	return is_scrappable and scrap_output_id != &""


func scrap_yield() -> int:
	return maxi(1, scrap_output_count)


func is_lockpick_tool() -> bool:
	return lockpick_tier > 0 and not is_drill


func is_drill_tool() -> bool:
	return is_drill


func lockpick_hits_for(kind: StringName) -> int:
	if kind == &"atm":
		return maxi(1, lockpick_atm_hits)
	if kind == &"door":
		return maxi(1, lockpick_door_hits)
	return maxi(1, lockpick_car_hits)


## Where the held model sits on the third-person grip
## ([method CharacterVisual.set_held_item]): [member tp_hold_rotation] and
## [member tp_hold_scale] around the model, then [member tp_hold_offset].
func tp_hold_transform() -> Transform3D:
	var s := Vector3(maxf(tp_hold_scale.x, 0.01), maxf(tp_hold_scale.y, 0.01), maxf(tp_hold_scale.z, 0.01))
	var rot := Basis.from_euler(Vector3(deg_to_rad(tp_hold_rotation.x), deg_to_rad(tp_hold_rotation.y),
		deg_to_rad(tp_hold_rotation.z)))
	return Transform3D(rot * Basis.from_scale(s), tp_hold_offset)


func is_carry_only() -> bool:
	return carry_only


## A drawer tray takes it ([member StorageVolume.drawer]): not [member bulky],
## not hands-only, and not a furniture / machine kit (they all come in the
## [constant Placeholder.KIT_BOX]); a trap bomb held while placing is small.
func fits_drawer() -> bool:
	return not bulky and not carry_only and not boxed and not shows_ghost_only()


## Loose, it shows as the kit box: a furniture / machine kit (not a hands-only
## machine carried as itself), or a [member boxed] item.
func drops_as_box() -> bool:
	if boxed:
		return true
	return is_placeable() and not (carry_only and placeable_scene != null)


func is_placeable() -> bool:
	return use_action == UseAction.PLACE or category == Category.PLACEABLE


## Selected in the quick slot, this shows only its build ghost and nothing in
## the hands (furniture kits; not [member held_while_placing] items).
func shows_ghost_only() -> bool:
	return is_placeable() and not held_while_placing


func is_weapon() -> bool:
	return weapon_kind != WeaponKind.NONE or category == Category.WEAPON


func is_melee_weapon() -> bool:
	return weapon_kind == WeaponKind.MELEE


func is_gun() -> bool:
	return weapon_kind == WeaponKind.GUN


## X puts the quick-slot item away (empty hands, the slot stays selected):
## any pocket item. Guns play their draw clip backward; the rest just leave
## the hands. Hands-only items (printers, money bags) never sit in a slot.
func is_holsterable() -> bool:
	return is_valid() and not is_carry_only()


## A board you stand on ([SkateController]).
func is_rideable() -> bool:
	return use_action == UseAction.RIDE


## The board's riding numbers and parts (RIDE items; the street deck's when
## the item has none).
func board_stats() -> SkateBoardStats:
	return board if board != null else SkateBoardStats.street()


func is_throwable() -> bool:
	return use_action == UseAction.THROW


func uses_magazine() -> bool:
	return is_gun() and magazine_size > 0


## Cops clock this the same way they clock a drawn gun. Weed and product
## bricks set [member illegal]; guns already alert on their own.
func alerts_police() -> bool:
	return is_gun() or illegal


func is_smoke() -> bool:
	return use_action == UseAction.SMOKE


func is_consume() -> bool:
	return use_action == UseAction.CONSUME


## E stores the world pickup in the pockets ([member carry_only] is the opposite).
func is_pocketable() -> bool:
	return is_valid() and not is_carry_only()


## Selected quick-slot copy floats as a physics prop in the hands: pans and
## pots (they hold food). Other pocket items, food and drinks included, use
## the first-person hand, guns the FPS viewmodel, and furniture kits show the
## build ghost.
func uses_hand_proxy() -> bool:
	if not is_valid() or is_gun() or is_armor() or is_carry_only() or is_placeable():
		return false
	return KitchenCatalog.is_cookware(id)


func is_food() -> bool:
	return category == Category.FOOD and not is_smoke()


func is_drink() -> bool:
	if not is_food():
		return false
	var key := String(id)
	if key.contains("drink") or key.contains("bottle") \
			or key.contains("coffee") or key.contains("water"):
		return true
	if mesh_kind == MeshKind.BOTTLE:
		return true
	return drink


## Health one unit gives back when eaten or drunk ([method Player._server_consume_item]).
func health_on_eat() -> float:
	return 0.0 if not is_food() or makes_sick else maxf(health_restore, 0.0)


## Food and drinks: what one unit gives back, built from the item's own
## numbers ("Restores 40 health and 42 hunger."); "" for anything else. Plain
## English with the numbers in: the screen translates it through its
## template ([method info_text], or a Label's own translation).
func restore_line() -> String:
	if not is_food():
		return ""
	var hp := roundi(health_on_eat())
	var food := roundi(maxf(hunger_restore, 0.0))
	if hp > 0 and food > 0:
		return "Restores %d health and %d hunger." % [hp, food]
	if hp > 0:
		return "Restores %d health." % hp
	if food > 0:
		return "Restores %d hunger." % food
	return ""


## Drills: jobs left on the one drill [param row] holds (a bag, storage or
## pickup row; its [code]uses[/code] field, absent = fresh = [member drill_jobs],
## the same rule as [method DrillSocket.server_place]). -1 for anything else.
func drill_uses_left(row: Dictionary = {}) -> int:
	if not is_drill:
		return -1
	var left := int(row.get("uses", drill_jobs))
	return drill_jobs if left <= 0 else mini(left, drill_jobs)


## Drills: "Uses left: 1 / 2" for the drill in [param row] ([method
## drill_uses_left]); "" for anything else. Plain English with the numbers in,
## like [method restore_line]: the screen translates it through its template.
func uses_line(row: Dictionary = {}) -> String:
	var left := drill_uses_left(row)
	if left < 0:
		return ""
	# TRANSLATORS: item tooltip line under a drill's description: drill jobs left on this drill / jobs a new one has.
	return "Uses left: %d / %d" % [left, drill_jobs]


## Tooltip text for shop cards and other item lists, in this screen's
## language: the description, a drill's uses left ([method uses_line], full
## for a shop's fresh one, [param row] for one in a bag or storage), then for
## food and drinks what it restores and its buffs ([method FoodBuffs.describe]),
## one per line. Never sent or saved.
func info_text(row: Dictionary = {}) -> String:
	var lines := PackedStringArray()
	if not description.is_empty():
		lines.append(Loc.text(description))
	var uses := uses_line(row)
	if not uses.is_empty():
		lines.append(Loc.text(uses))
	var restore := restore_line()
	if not restore.is_empty():
		lines.append(Loc.text(restore))
	if is_food():
		var buffs := FoodBuffs.describe(id)
		if not buffs.is_empty():
			lines.append("  ·  ".join(buffs))
	return "\n".join(lines)


## Food that a hot pan or pot turns into something else.
func can_cook() -> bool:
	return cook_into != &""


func is_valid() -> bool:
	return id != &""


func is_armor() -> bool:
	return armor_slot != ArmorSlot.NONE


## Worn armor that loses durability when hit and breaks at 0.
func wears() -> bool:
	return is_armor() and max_durability > 0.0 and damage_reduction > 0.0


func armor_bone_name() -> StringName:
	if armor_bone != &"":
		return armor_bone
	if armor_slot == ArmorSlot.HEAD:
		return &"head"
	if armor_slot == ArmorSlot.BODY or armor_slot == ArmorSlot.CHEST:
		return &"body"
	return &""


static func armor_slot_name(slot: int) -> String:
	match slot:
		ArmorSlot.HEAD:
			return "Head"
		ArmorSlot.BODY:
			return "Body"
		ArmorSlot.LEGS:
			return "Pants"
		ArmorSlot.BOOTS:
			return "Boots"
		ArmorSlot.CHEST:
			return "Chest armor"
		ArmorSlot.LEGS_ARMOR:
			return "Legs armor"
		ArmorSlot.GLOVES:
			return "Gloves"
		ArmorSlot.GLASSES:
			return "Glasses"
		ArmorSlot.MASK:
			return "Mask"
		_:
			return ""
