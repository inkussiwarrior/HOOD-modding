@tool
class_name HeistSite
extends Area3D

## One heist location in world.tscn. Drop it over an apartment, set
## [member site_id] to a `site` from [HeistCatalog] and size the child `Shape`
## to the rooms. Everything else is optional children you can move by hand:
##
##   Shape        CollisionShape3D  — interior volume. First player in = breach.
##   Shape*       More boxes (ShapeStrongroom...) for a site that is not one
##                box: a room off the side, an upper floor sticking out.
##   Door         Marker3D          — where the "Breach" pin sits. Falls back to origin.
##   CameraFocus  Marker3D          — planner map fly-to point. Falls back to origin.
##   Loot         Node3D            — holds [MoneyStack] instances (any count).
##   RivalSpawns  Node3D            — Marker3D children; reinforcements appear here.
##   PoliceEntry  Marker3D          — outside the front door, on the street side:
##                where police called by the alarm head ([method police_entry],
##                rows with `police_on_breach`). Falls back to `Door`.
##
## Every gang hangout ([NpcGroupPoint] with a faction) in the same building
## scene is this heist's crew ([method claim_crews]): it stays empty until the
## heist starts from the Mission Planner and empties again when the run ends.
## Cop and pedestrian hangouts there (the bank's guards) stay out as always.
##
## The site never owns state. [Heists] rolls stack values on start and asks
## this node for positions / who is inside.

const GROUP := &"heist_site"
## A lock this far outside the volume still counts (the entrance door).
const LOCK_MARGIN := 1.2
## `SwingDoor.GROUP` (the script has no class_name).
const DOOR_GROUP := &"swing_door"

@export var site_id: StringName = &"":
	set(value):
		site_id = value
		update_configuration_warnings()
## Metres around the site inside which living rival gang members count as
## "still defending". Reinforcements wait until this hits zero.
@export_range(4.0, 60.0, 0.5) var rival_radius: float = 18.0


func _ready() -> void:
	add_to_group(GROUP)
	if Engine.is_editor_hint():
		return
	collision_layer = 0
	collision_mask = 2 # players
	monitoring = true
	monitorable = false
	input_ray_pickable = false
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)
	# Before the director first ticks: the crew must never fill on load.
	claim_crews()


func _get_configuration_warnings() -> PackedStringArray:
	var out := PackedStringArray()
	if site_id == &"":
		out.append("Set site_id to a HeistCatalog `site` (e.g. sewer_stash).")
	if get_node_or_null(^"Shape") == null:
		out.append("Add a CollisionShape3D named Shape covering the interior.")
	return out


static func find(id: StringName, tree: SceneTree = null) -> HeistSite:
	var scene := tree
	if scene == null and Engine.get_main_loop() is SceneTree:
		scene = Engine.get_main_loop() as SceneTree
	if scene == null:
		return null
	for node: Node in scene.get_nodes_in_group(GROUP):
		var site := node as HeistSite
		if site != null and site.site_id == id:
			return site
	return null


func heist_id() -> StringName:
	return StringName(HeistCatalog.heist_for_site(site_id).get("id", &""))


func door_position() -> Vector3:
	var door := get_node_or_null(^"Door") as Node3D
	return door.global_position if door != null else global_position


## Where the police called by this site's alarm pull up and go in on foot
## ([method PoliceChaseDirector.unit_point]): the `PoliceEntry` marker outside
## the front door, else the `Door` (breach) marker.
func police_entry() -> Vector3:
	var entry := get_node_or_null(^"PoliceEntry") as Node3D
	return entry.global_position if entry != null else door_position()


func focus_position() -> Vector3:
	var focus := get_node_or_null(^"CameraFocus") as Node3D
	return focus.global_position if focus != null else global_position


func stack_nodes() -> Array[Node3D]:
	var out: Array[Node3D] = []
	var loot := get_node_or_null(^"Loot")
	if loot == null:
		return out
	for child: Node in loot.get_children():
		if child is Node3D and child.has_method("stack_value"):
			out.append(child as Node3D)
	return out


## Printer racks (and loose printers) sitting inside this apartment. Used for
## the printer pins of a guided job with `bonus_loot` ([method Heists.printer_pins]).
func contraband_nodes() -> Array[Node3D]:
	var out: Array[Node3D] = []
	if Engine.is_editor_hint() or not is_inside_tree():
		return out
	for node: Node in get_tree().get_nodes_in_group(MoneyPrinterCatalog.GROUP_RACK):
		var rack := node as Node3D
		if rack == null or not contains_point(rack.global_position):
			continue
		if rack.has_method("mounted_count") and int(rack.call("mounted_count")) <= 0:
			continue
		out.append(rack)
	for node: Node in get_tree().get_nodes_in_group(MoneyPrinterCatalog.GROUP_PRINTER):
		var printer := node as Node3D
		if printer == null or not contains_point(printer.global_position):
			continue
		if printer.get_parent() != null and printer.get_parent().is_in_group(MoneyPrinterCatalog.GROUP_RACK):
			continue
		out.append(printer)
	return out


func rival_points() -> Array[Vector3]:
	var out: Array[Vector3] = []
	var root := get_node_or_null(^"RivalSpawns")
	if root == null:
		return out
	for child: Node in root.get_children():
		if child is Node3D:
			out.append((child as Node3D).global_position)
	return out


func players_inside() -> Array[Player]:
	var out: Array[Player] = []
	if not monitoring:
		return out
	for body: Node3D in get_overlapping_bodies():
		var player := body as Player
		if player != null and not player.is_dead():
			out.append(player)
	return out


func contains_point(point: Vector3, margin: float = 0.0) -> bool:
	var shape := get_node_or_null(^"Shape") as CollisionShape3D
	if shape == null or shape.shape == null:
		return global_position.distance_to(point) < 6.0
	if not (shape.shape is BoxShape3D):
		return shape.global_position.distance_to(point) < 6.0
	for child: Node in get_children():
		var part := child as CollisionShape3D
		if part != null and String(part.name).begins_with("Shape") 				and _box_holds(part, point, margin):
			return true
	return false


## True when [param point] is inside the box of [param part], grown by
## [param margin]. Non-box shapes hold nothing.
static func _box_holds(part: CollisionShape3D, point: Vector3, margin: float) -> bool:
	var box := part.shape as BoxShape3D
	if box == null:
		return false
	var local := part.global_transform.affine_inverse() * point
	var half := box.size * 0.5 + Vector3.ONE * margin
	return absf(local.x) <= half.x and absf(local.y) <= half.y and absf(local.z) <= half.z


## Living gang members of `faction` around the site.
func rivals_alive(faction: StringName) -> int:
	if not is_inside_tree():
		return 0
	var n := 0
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var gang := node as GangNpc
		if gang == null or gang.faction != faction or gang.is_dead():
			continue
		if gang.global_position.distance_to(global_position) <= rival_radius:
			n += 1
	return n


## Cop hangouts ([NpcGroupPoint] crowd COPS) in this site's building scene:
## the posted guards (the Midtown Bank's). Guard waves copy their uniform,
## vest and post ([method guard_post_near], [method Heists._spawn_wave]).
func guard_posts() -> Array[NpcGroupPoint]:
	var out: Array[NpcGroupPoint] = []
	var root := get_parent()
	if root == null:
		return out
	for node: Node in root.find_children("*", "NpcGroupPoint", true, false):
		var point := node as NpcGroupPoint
		if point != null and point.crowd_kind() == &"base_cop":
			out.append(point)
	return out


## The site's guard post nearest [param at] (a guard wave member takes its
## look and post zone), or null when the site has none.
func guard_post_near(at: Vector3) -> NpcGroupPoint:
	var best: NpcGroupPoint = null
	var best_d := INF
	for point: NpcGroupPoint in guard_posts():
		var d := point.global_position.distance_squared_to(at)
		if d < best_d:
			best_d = d
			best = point
	return best


## Living guards posted at this site (a hangout of [method guard_posts], so
## guard waves too) around it. Police that drove in for the alarm have no post
## and do not count.
func guards_alive() -> int:
	if not is_inside_tree():
		return 0
	var root := get_parent()
	var n := 0
	for node: Node in get_tree().get_nodes_in_group(PoliceNpc.POLICE_GROUP):
		var cop := node as PoliceNpc
		if cop == null or cop.health <= 0.0 or not is_instance_valid(cop.hangout_point):
			continue
		if root == null or not root.is_ancestor_of(cop.hangout_point):
			continue
		if cop.global_position.distance_to(global_position) <= rival_radius \
				or contains_point(cop.global_position, LOCK_MARGIN):
			n += 1
	return n


## Hook for the host when a run starts on this site. Stacks re-read their
## state off [Heists]; nothing else to do yet, kept for later site scripts.
func on_heist_started() -> void:
	pass


## The gang hangouts of this site's building scene (the scene root is this
## node's parent): tags each with [member NpcGroupPoint.heist_site_id], so the
## director only fills it while this heist runs. Cop and pedestrian hangouts
## are not crew and are left alone. Returns the claimed points.
func claim_crews() -> Array[NpcGroupPoint]:
	var out: Array[NpcGroupPoint] = []
	var root := get_parent()
	if root == null or site_id == &"" or Engine.is_editor_hint():
		return out
	for node: Node in root.find_children("*", "NpcGroupPoint", true, false):
		var point := node as NpcGroupPoint
		if point == null or point.crowd_faction() == &"":
			continue
		point.heist_site_id = site_id
		out.append(point)
	return out


## Host-only. Put the apartment this site lives in back to its placed state:
## every door shut and locked the way it was authored, and every hangout
## spawner emptied so it can fill again. Money stacks come back on their own
## once [Heists] drops the packed run. Doors that belong to the site from
## outside its building (inside the box or within [constant LOCK_MARGIN],
## or naming it in `heist_site_id`, like the sewer `StashDoor`) shut and
## relock too. [SwingDoor.restore_closed] replicates to every peer, and late
## joiners ask each door for its state.
func reset_area() -> void:
	var root := get_parent()
	if root == null:
		return
	var nodes: Array[Node] = [root]
	nodes.append_array(root.find_children("*", "", true, false))
	# Drill plates first: a rig left on a safe or door goes back to whoever
	# planted it, so every plate is free for the next run and nothing still
	# drilling opens a lock after the run ([method DrillSocket.server_return_rig]).
	for door: Node3D in site_doors():
		nodes.append_array(door.find_children("*", "DrillSocket", true, false))
	for node: Node in nodes:
		var socket := node as DrillSocket
		if socket != null and socket.occupied and socket.heist_site_id() == site_id:
			socket.server_return_rig()
	var done: Dictionary = {}
	for node: Node in nodes:
		if node is DrillSocket:
			continue
		if node is NpcGroupPoint:
			(node as NpcGroupPoint).reset_roster()
		elif node.has_method(&"restore_closed"):
			node.call(&"restore_closed")
			done[node] = true
	for door: Node3D in site_doors():
		if not done.has(door):
			door.call(&"restore_closed")


## Every SwingDoor (`swing_door` group) whose lock belongs to this site
## (its `heist_site()`: inside the box, within [constant LOCK_MARGIN], or
## named in `heist_site_id`).
func site_doors() -> Array[Node3D]:
	var out: Array[Node3D] = []
	if not is_inside_tree() or site_id == &"":
		return out
	for node: Node in get_tree().get_nodes_in_group(DOOR_GROUP):
		var door := node as Node3D
		if door != null and door.has_method(&"heist_site") \
				and StringName(door.call(&"heist_site")) == site_id:
			out.append(door)
	return out


func _on_body_entered(body: Node) -> void:
	if Engine.is_editor_hint() or not (body is Player):
		return
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		return
	aggro_inside(body as Player)
	if Heists != null:
		Heists.server_site_entered(site_id, body)


## Server: a player walked into the site (heist running or not), so every
## rival gang member inside the box ([constant LOCK_MARGIN] round it)
## draws on them at once, no suspicion eye. Their hangout shares the alert.
## Harbour Boys let a trespasser be until the First Job is handed over
## ([method GangNpc.harbour_wary]), unless this site's heist is running.
func aggro_inside(player: Player) -> int:
	if player == null or player.is_dead() or not is_inside_tree():
		return 0
	var drawn := 0
	var harbour_blind := not GangNpc.harbour_wary() \
		and not (Heists != null and Heists.site_open(site_id))
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var gang := node as GangNpc
		if gang == null or gang.is_dead() or gang.is_family_crew() or gang.is_hunting():
			continue
		if harbour_blind and gang.faction == &"harbour":
			continue
		if not contains_point(gang.global_position, LOCK_MARGIN):
			continue
		gang.join_chase(player)
		drawn += 1
	return drawn


## The site a lock or safe belongs to: the [HeistSite] whose volume it sits
## in (or on the edge of, for the entrance door). Empty if none, so the other
## flats in a building that holds a heist stay free to break into.
## A site whose box holds the spot wins over one that only reaches it with
## [constant LOCK_MARGIN]: the Harbour Den vault safe sits inside the den but
## within the margin of the tenement next door, and used to take the
## tenement's lock rule (no drill during the den job).
static func site_of(node: Node3D) -> StringName:
	if node == null or not node.is_inside_tree():
		return &""
	var near: StringName = &""
	for site: Node in node.get_tree().get_nodes_in_group(GROUP):
		var heist_site := site as HeistSite
		if heist_site == null:
			continue
		if heist_site.contains_point(node.global_position):
			return heist_site.site_id
		if near == &"" and heist_site.contains_point(node.global_position, LOCK_MARGIN):
			near = heist_site.site_id
	return near


## Locks at a heist site only give while that heist runs.
static func lock_allowed(site_id: StringName) -> bool:
	return site_id == &"" or Heists == null or Heists.site_open(site_id)
