@tool
class_name SocketPlace
extends RefCounted

## Builds the node for a [SocketCatalog] row and finds or makes its parent
## folders. The Quest Sockets tab wraps these in one undo action; the headless
## check calls [method place] directly.


## A new, detached node for [param row]: the right type, script or scene,
## name and properties (no transform, no owner).
static func make_node(row: Dictionary, node_name := "") -> Node3D:
	var node: Node3D
	if not String(row["scene"]).is_empty():
		var packed := load(row["scene"]) as PackedScene
		node = packed.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) as Node3D
	else:
		node = Node3D.new() if row["script"] == SocketCatalog.GRAFFITI_SPOT else Marker3D.new()
		node.set_script(load(row["script"]))
	node.name = node_name if not node_name.is_empty() else String(row["name"])
	var props: Dictionary = row["props"]
	for key: String in props:
		node.set(key, props[key])
	return node


## Where [param parent_path] (from the world root) stands now:
## `parent` is the deepest folder that exists, `chain` the folders still to
## make (outermost first, already nested in each other, detached), `leaf` the
## folder the socket goes in (the last of `chain`, or `parent`).
static func parent_plan(root: Node, parent_path: String) -> Dictionary:
	var parent := root
	var chain: Array[Node] = []
	if not parent_path.is_empty():
		for part: String in parent_path.split("/"):
			if chain.is_empty():
				var next := parent.get_node_or_null(NodePath(part))
				if next != null:
					parent = next
					continue
			var folder := Node3D.new()
			folder.name = part
			if not chain.is_empty():
				chain.back().add_child(folder)
			chain.append(folder)
	return {"parent": parent, "chain": chain, "leaf": chain.back() if not chain.is_empty() else parent}


## The next free graffiti node name under [param holder] (GraffitiSpot1, 2, ...).
static func graffiti_name(holder: Node) -> String:
	var i := 1
	while holder != null and holder.has_node(NodePath("GraffitiSpot%d" % i)):
		i += 1
	return "GraffitiSpot%d" % i


## World transform of [param node] (identity for a plain Node, whose Node3D
## children are placed in world space).
static func global_of(node: Node) -> Transform3D:
	var xf := Transform3D.IDENTITY
	while node != null and node is Node3D:
		if node.is_inside_tree():
			return (node as Node3D).global_transform * xf
		xf = (node as Node3D).transform * xf
		node = node.get_parent()
	return xf


## Places [param row] at world [param xf] under [param root] without undo
## (headless checks): makes the folders, sets every owner. Returns the node.
static func place(root: Node, row: Dictionary, xf: Transform3D) -> Node3D:
	var plan := parent_plan(root, row["parent"])
	var chain: Array[Node] = plan["chain"]
	var leaf: Node = plan["leaf"]
	var node_name := graffiti_name(leaf) if row["kind"] == SocketCatalog.KIND_GRAFFITI else ""
	var node := make_node(row, node_name)
	if not chain.is_empty():
		(plan["parent"] as Node).add_child(chain[0], true)
		for folder: Node in chain:
			folder.owner = root
	leaf.add_child(node, true)
	node.owner = root
	node.transform = global_of(leaf).affine_inverse() * xf
	return node
