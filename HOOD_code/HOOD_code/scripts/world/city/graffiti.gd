@tool
class_name Graffiti
extends Node

## Community graffiti. Every [GraffitiSpot] under the world shows one image
## from [constant FOLDER], picked again each time the world loads (not saved).
## A new PNG dropped in the folder joins the pool with no code: the folder is
## listed at run time through [method ResourceLoader.list_directory], which
## also works in an exported build (only the `.import` remaps are there).
##
## The host picks, on the title-screen world or a world it loads live, and
## sends its picks to each client once that client's world is up
## ([signal Net.peer_ready]); a client's spots stay blank until then.
##
## Each spot is a shaded, alpha-scissor quad 1.5 cm off the wall (opaque pass,
## no shadow, one shared material per image, a View-distance-scaled draw
## range), not a [Decal]. Measured 2026-11-01 (worker PC, 1080p, five views):
## frame, CPU and GPU time the same within noise for none / quads / decals
## (GPU 0.50-0.70 ms each); a quad adds one draw where it is in view; the
## decal atlas added 85 MB of texture memory for the five images, the quads'
## BC3 textures 6.7 MB. On the flat street walls they look the same, except
## the decal is filtered smooth (decal filter is a project setting) where the
## quad keeps the world's nearest-mipmap pixels; a decal also paints props
## and passers-by inside its box.

const FOLDER := "res://assets/Community/Graffiti/"
const EXTENSIONS: Array[String] = ["png", "jpg", "jpeg", "webp"]
## Try not to show the same image twice within this many metres.
const SPREAD := 60.0
const PAINT := preload("res://resources/world/graffiti_paint.tres")

static var _materials: Dictionary = {}
static var _quad: QuadMesh

## Spot path from the world root -> image file name.
var _picks: Dictionary = {}


## Image file names in [param folder] ("pig.png"), sorted. Empty when the
## folder is missing or holds no images.
static func images(folder: String = FOLDER) -> PackedStringArray:
	var out := PackedStringArray()
	if not DirAccess.dir_exists_absolute(folder):
		return out
	for entry: String in ResourceLoader.list_directory(folder):
		if entry.get_extension().to_lower() in EXTENSIONS:
			out.append(entry)
	out.sort()
	return out


## The shared material for one image, or null when it is not in the folder.
static func material_for(image: String) -> StandardMaterial3D:
	if image == "":
		return null
	if _materials.has(image):
		return _materials[image]
	var path := FOLDER + image
	if not ResourceLoader.exists(path):
		return null
	var tex := load(path) as Texture2D
	if tex == null:
		return null
	var mat := PAINT.duplicate() as StandardMaterial3D
	mat.resource_name = "Graffiti_%s" % image.get_basename()
	mat.albedo_texture = tex
	_materials[image] = mat
	return mat


## One 1 x 1 quad every spot shares (each spot scales its own node).
static func quad() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2.ONE
	return _quad


## One image per spot (path from [param root] -> file name). Random from the
## spot's pool, preferring images not already shown within [constant SPREAD]
## and, among those, the least used so far. No images: an empty result.
static func roll(spots: Array, root: Node, pool: PackedStringArray, rng_seed: int) -> Dictionary:
	var picks := {}
	if pool.is_empty():
		return picks
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed
	var order: Array = spots.duplicate()
	order.sort_custom(func(a: Node, b: Node) -> bool: return str(root.get_path_to(a)) < str(root.get_path_to(b)))
	for i: int in range(order.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var swap: Variant = order[i]
		order[i] = order[j]
		order[j] = swap
	var used := {}
	var shown: Array = []
	for spot: GraffitiSpot in order:
		var far := {}
		var best_far := -1.0
		for image: String in spot.allowed(pool):
			var d := INF
			for entry: Array in shown:
				if entry[1] == image:
					d = minf(d, spot.global_position.distance_to(entry[0]))
			far[image] = d
			best_far = maxf(best_far, d)
		var keep: Array[String] = []
		var least := 1 << 30
		for image: String in far:
			var ok := float(far[image]) >= SPREAD if best_far >= SPREAD else is_equal_approx(float(far[image]), best_far)
			if not ok:
				continue
			var count := int(used.get(image, 0))
			if count < least:
				least = count
				keep.clear()
			if count == least:
				keep.append(image)
		var pick := keep[rng.randi_range(0, keep.size() - 1)]
		used[pick] = int(used.get(pick, 0)) + 1
		shown.append([spot.global_position, pick])
		picks[str(root.get_path_to(spot))] = pick
	return picks


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	if not Net.peer_ready.is_connected(_on_peer_ready):
		Net.peer_ready.connect(_on_peer_ready)
	_start.call_deferred()


## Every spot under this world.
func spots() -> Array:
	var root := get_parent()
	var out: Array = []
	for node: Node in get_tree().get_nodes_in_group(GraffitiSpot.GROUP):
		if root.is_ancestor_of(node):
			out.append(node)
	return out


func current_picks() -> Dictionary:
	return _picks.duplicate()


## Host: pick again with [param rng_seed] from [param pool] (the folder by
## default) and show it. Clients get it as their worlds come up.
func reroll(rng_seed: int, pool: PackedStringArray = images()) -> void:
	apply(roll(spots(), get_parent(), pool, rng_seed))


## Shows [param picks] (path -> image); a spot missing from it goes blank.
func apply(picks: Dictionary) -> void:
	_picks = picks.duplicate()
	var root := get_parent()
	for spot: GraffitiSpot in spots():
		spot.show_image(String(_picks.get(str(root.get_path_to(spot)), "")))


func _start() -> void:
	if NetUtil.is_server(self) and _picks.is_empty():
		reroll(randi())


func _on_peer_ready(peer: int) -> void:
	if not is_inside_tree() or not NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	if peer == multiplayer.get_unique_id() or not multiplayer.get_peers().has(peer):
		return
	if _picks.is_empty():
		reroll(randi())
	_rpc_picks.rpc_id(peer, _picks)


@rpc("authority", "call_remote", "reliable")
func _rpc_picks(picks: Dictionary) -> void:
	if not NetUtil.from_server(self):
		return
	apply(picks)
