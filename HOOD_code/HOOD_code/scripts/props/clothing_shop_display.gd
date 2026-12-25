@tool
extends Node3D

## Shop clothing display that dresses itself: every scene in [member pieces]
## (clothing GLBs from assets/Clothing/...) is instanced at run time under a
## "Clothes" child and painted like a worn piece
## ([method CharacterVisual.finish_worn_materials]: its shared photo-sheet
## material, never tinted), the same on every peer. Swap the clothes by
## editing [member pieces] on the instance; nothing else changes.
##
## [enum Layout]: RAIL hangs the pieces side-on along local X on hangers (a
## rack or wall rail, top of each piece just under [member rail_height]);
## WORN puts every piece on the "Figure" child (or the origin) in its rest
## pose (a mannequin: the clothing rigs share BaseCharacterPSX's rest pose,
## so pants, boots and gloves fit the same way); SPOTS stands piece i on
## the Marker3D child "Spot<i>" (bottom centre of the piece on the marker:
## hats on a hat stand or a table).
##
## The node has a script, so the interior bake leaves it live: give the scene
## its own collision.

enum Layout { RAIL, WORN, SPOTS }

## Clothing scenes, in order along the rail / spot by spot.
@export var pieces: Array[PackedScene] = []:
	set(value):
		pieces = value
		_queue_dress()
@export var layout := Layout.RAIL:
	set(value):
		layout = value
		_queue_dress()
@export_group("Rail")
## Length of the rail the pieces spread over (local X, centred).
@export var rail_length := 1.4:
	set(value):
		rail_length = value
		_queue_dress()
## Height of the rail top above this node.
@export var rail_height := 1.58:
	set(value):
		rail_height = value
		_queue_dress()
## Hanger drawn under the rail for each piece (null = none).
@export var hanger: Mesh:
	set(value):
		hanger = value
		_queue_dress()
## How far below the rail top a hung piece's top sits (the hanger's neck).
@export var hang_drop := 0.07:
	set(value):
		hang_drop = value
		_queue_dress()

var _dirty := false


func _ready() -> void:
	_dress()


func _queue_dress() -> void:
	if not is_inside_tree() or _dirty:
		return
	_dirty = true
	_dress.call_deferred()


func _dress() -> void:
	_dirty = false
	for old: Node in [get_node_or_null(^"Clothes"), get_node_or_null(^"Hangers")]:
		if old != null:
			remove_child(old)
			old.queue_free()
	var clothes := Node3D.new()
	clothes.name = "Clothes"
	add_child(clothes)
	var hangers: Node3D = null
	var count := pieces.size()
	for i in count:
		var scene := pieces[i]
		if scene == null:
			continue
		var piece := scene.instantiate() as Node3D
		if piece == null:
			continue
		clothes.add_child(piece)
		var box := _bounds(piece)
		match layout:
			Layout.RAIL:
				var x := -rail_length * 0.5 + rail_length * (float(i) + 0.5) / float(count)
				# Side-on: the shoulders run across the rail.
				piece.transform = Transform3D(Basis(Vector3.UP, PI * 0.5),
					Vector3(x, rail_height - hang_drop - box.end.y, 0.0))
				if hanger != null:
					if hangers == null:
						hangers = Node3D.new()
						hangers.name = "Hangers"
						add_child(hangers)
					var mi := MeshInstance3D.new()
					mi.mesh = hanger
					mi.position = Vector3(x, rail_height, 0.0)
					hangers.add_child(mi)
			Layout.SPOTS:
				var spot := get_node_or_null("Spot%d" % i) as Node3D
				var at := spot.transform if spot != null else Transform3D.IDENTITY
				var foot := Vector3(box.get_center().x, box.position.y, box.get_center().z)
				piece.transform = at * Transform3D(Basis.IDENTITY, -foot)
			_:
				var figure := get_node_or_null(^"Figure") as Node3D
				piece.transform = figure.transform if figure != null else Transform3D.IDENTITY
		if not Engine.is_editor_hint():
			CharacterVisual.finish_worn_materials(piece, Color.WHITE)


## Bounds of every mesh under [param root], in its own frame.
static func _bounds(root: Node3D) -> AABB:
	var box := AABB()
	var started := false
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		var xf := Transform3D.IDENTITY
		var at: Node = mi
		while at != null and at != root:
			if at is Node3D:
				xf = (at as Node3D).transform * xf
			at = at.get_parent()
		var part := xf * mi.mesh.get_aabb()
		box = part if not started else box.merge(part)
		started = true
	return box
