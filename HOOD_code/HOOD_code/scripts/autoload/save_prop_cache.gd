class_name SavePropCache
extends RefCounted

## [SaveGame]'s live copy of the world's scene props ([code]scene_props[/code]
## in a save: scene path -> [code]to_save_state()[/code]), so an autosave only
## re-captures what changed. Capturing all ~2,300 of them (855 trash bags, 323
## storage furniture...) took 13-21 ms of main thread every autosave.
##
## - Scripts in [constant TRACKED] call [method SaveGame.mark_dirty] on every
##   change to their saved state (and when they enter or leave the tree); a
##   clean one is never asked again.
## - Every other scene prop is untracked: before each autosave a pre-pass
##   ([method prepass_step]) re-captures them a few per frame, and the save
##   frame asks again only those within [constant NEAR] of a player (whoever
##   could move an item in or out of one in between).
## - A background pass ([method step]) walks every scene prop a few at a time:
##   the first walk fills the cache after a load or reset, later walks catch
##   anything a missed mark left stale (debug builds warn once per script).
## - Cached states are private deep copies and never edited in place, so the
##   autosave hands [member out] to its writer thread as it is.
## Props placed by players (under [code]props_root[/code]) are saved as rows
## by [SaveGame]; tracked ones reuse their cached state ([method spawned_state]).

## Scripts that mark themselves dirty. A subclass that adds saved state is
## untracked until it marks that state too and is added here.
const TRACKED := {
	"res://scripts/props/world_prop.gd": true,
	"res://scripts/props/shopping_cart.gd": true,
	"res://scripts/props/trash_bag.gd": true,
	"res://scripts/props/storage_container.gd": true,
	"res://scripts/props/storage_furniture.gd": true,
	"res://scripts/props/fridge.gd": true,
	"res://scripts/props/drawer.gd": true,
	"res://scripts/props/apartment_cabinet.gd": true,
	"res://scripts/props/dumpster.gd": true,
	"res://scripts/props/switch_prop.gd": true,
	"res://scripts/props/cozy_lantern.gd": true,
	"res://scripts/stores/store_shelf.gd": true,
}
const GROUPS: Array[StringName] = [&"placed_prop", &"world_prop", &"vehicle"]
## Untracked props this close to a player are re-captured on the save frame.
const NEAR := 30.0

## path -> private state. What the save writes under [code]scene_props[/code].
var out: Dictionary = {}
## True while the host keeps the cache (saving on, a world loaded).
var live := false
## node -> its key in [member out].
var _path_of: Dictionary = {}
## key in [member out] -> node.
var _node_at: Dictionary = {}
## node -> true: changed since its last capture.
var _dirty: Dictionary = {}
## node -> true: in [member out] but not tracked, so re-captured every save.
var _untracked: Dictionary = {}
## Tracked props under props_root: node -> private state.
var _spawned: Dictionary = {}
## The background pass: nodes still to visit this walk, and where it is.
var _scan: Array = []
var _scan_at := 0
## The first walk since [method reset] is done: [member out] is complete.
var seeded := false
## The autosave pre-pass: untracked props left to re-capture, and where it is.
var _pre: Array = []
var _pre_at := 0
## The pre-pass finished since the last [method refresh].
var _prepassed := false
var _warned: Dictionary = {}


func reset() -> void:
	# A new dict: a writer thread may still hold the old one.
	out = {}
	_path_of.clear()
	_node_at.clear()
	_dirty.clear()
	_untracked.clear()
	_spawned.clear()
	_scan.clear()
	_scan_at = 0
	seeded = false
	_pre.clear()
	_pre_at = 0
	_prepassed = false


func mark(node: Object) -> void:
	_dirty[node] = true


## Background pass: visit scene props for about [param budget_usec]. The
## first walk after a reset fills the cache; later walks re-check it.
func step(world: Node, budget_usec: int) -> void:
	if world == null:
		return
	if _scan_at >= _scan.size():
		_scan.clear()
		for group: StringName in GROUPS:
			_scan.append_array(world.get_tree().get_nodes_in_group(group))
		_scan_at = 0
	var t0 := Time.get_ticks_usec()
	while _scan_at < _scan.size():
		var node: Variant = _scan[_scan_at]
		_scan_at += 1
		_visit(world, node, seeded)
		if Time.get_ticks_usec() - t0 >= budget_usec:
			break
	if _scan_at >= _scan.size():
		seeded = true


## Autosave due: re-capture the untracked props over the next frames.
func begin_prepass() -> void:
	_pre = _untracked.keys()
	_pre_at = 0
	_prepassed = false


## One frame of the pre-pass (about [param budget_usec]). True when done.
func prepass_step(world: Node, budget_usec: int) -> bool:
	var t0 := Time.get_ticks_usec()
	while _pre_at < _pre.size():
		var node: Variant = _pre[_pre_at]
		_pre_at += 1
		_visit(world, node, true)
		if Time.get_ticks_usec() - t0 >= budget_usec:
			break
	if _pre_at < _pre.size():
		return false
	_pre.clear()
	_prepassed = true
	return true


## Before a save: finish the first walk if it is still going, re-capture what
## was marked, then the untracked props: after a pre-pass only those within
## [constant NEAR] of [param players], otherwise all. [member out] is then
## what a full capture would give.
func refresh(world: Node, players: PackedVector3Array = PackedVector3Array()) -> void:
	if not seeded:
		step(world, 1 << 40)
	for node: Variant in _dirty.keys():
		_spawned.erase(node)
		_visit(world, node, false)
	_dirty.clear()
	var all := not _prepassed
	_prepassed = false
	for node: Variant in _untracked.keys():
		if all or _near(node, players):
			_visit(world, node, true)


## A tracked prop under props_root: its cached state while clean.
func spawned_state(node: Node) -> Variant:
	if live and _spawned.has(node) and not _dirty.has(node):
		return _spawned[node]
	var state: Variant = node.call(&"to_save_state")
	if live and is_tracked(node):
		state = _private(state)
		_spawned[node] = state
	return state


static func _near(node: Variant, players: PackedVector3Array) -> bool:
	var n3: Node3D = null
	if is_instance_valid(node):
		n3 = node as Node3D
	if n3 == null:
		return true
	var at := n3.global_position
	for p: Vector3 in players:
		if at.distance_squared_to(p) <= NEAR * NEAR:
			return true
	return false


func is_tracked(node: Object) -> bool:
	var script := node.get_script() as Script
	return script != null and TRACKED.has(script.resource_path)


## Empty when [member out] equals [param full] (a full capture), else the
## first difference. Smoke and the save bench check the cache with it.
## [param skip_marked]: props marked since the last save are not compared
## (the next save re-captures them anyway).
func diff(full: Dictionary, skip_marked: bool = false) -> String:
	for key: Variant in full:
		if not out.has(key):
			return "missing %s" % key  # NO_TRANSLATE
		if skip_marked and _dirty.has(_node_at.get(key)):
			continue
		if out[key] != full[key]:
			return "stale %s: cached %s, live %s" % [key, out[key], full[key]]  # NO_TRANSLATE
	for key: Variant in out:
		if not full.has(key):
			return "extra %s" % key  # NO_TRANSLATE
	return ""


func _visit(world: Node, node: Variant, check: bool) -> void:
	var old: String = _path_of.get(node, "")
	if not _wanted(world, node):
		if is_instance_valid(node) and (node as Node).get_parent() == world.get(&"props_root"):
			_check_spawned(node as Node, check)
		_forget(node, old)
		return
	var path := SaveGame._scene_path(world, node as Node)
	if old != "" and old != path:
		_drop_key(old, node)
	var state: Variant = (node as Node).call(&"to_save_state")
	var tracked := is_tracked(node as Object)
	# Captured as it is now: an earlier mark is settled (every map prop marks
	# itself on its first tick after a load, while the first walk runs).
	var was_dirty := _dirty.erase(node)
	if check and old == path and out.has(path):
		if out[path] == state:
			return
		if tracked and not was_dirty:
			_warn_drift(node as Node, path)
	out[path] = _private(state)
	_path_of[node] = path
	_node_at[path] = node
	if tracked:
		_untracked.erase(node)
	else:
		_untracked[node] = true


## The rules of the old full capture: every world_prop; placed_prop and
## vehicles outside props_root, minus removed scene props and ambient traffic.
func _wanted(world: Node, node: Variant) -> bool:
	if not is_instance_valid(node):
		return false
	var n := node as Node
	if n == null or not n.is_inside_tree() or not n.has_method(&"to_save_state"):
		return false
	if n.is_in_group(&"world_prop"):
		return true
	if n.get_parent() == world.get(&"props_root"):
		return false
	if n.is_in_group(&"placed_prop") and not (n.has_meta(&"scene_prop_removed") \
			and bool(n.get_meta(&"scene_prop_removed"))):
		return true
	if n.is_in_group(&"vehicle"):
		return not (n.has_method(&"is_ambient_traffic") and bool(n.call(&"is_ambient_traffic")))
	return false


func _forget(node: Variant, old: String) -> void:
	if old != "":
		_drop_key(old, node)
	_path_of.erase(node)
	_untracked.erase(node)


func _drop_key(path: String, node: Variant) -> void:
	if _node_at.get(path) == node:
		out.erase(path)
		_node_at.erase(path)


func _check_spawned(node: Node, check: bool) -> void:
	if not check or not _spawned.has(node) or _dirty.has(node):
		return
	var state: Variant = node.call(&"to_save_state")
	if _spawned[node] != state:
		_warn_drift(node, String(node.name))
		_spawned[node] = _private(state)


func _warn_drift(node: Node, path: String) -> void:
	var script := node.get_script() as Script
	var key := script.resource_path if script != null else node.get_class()
	if _warned.has(key) or not OS.is_debug_build():
		return
	_warned[key] = true
	push_warning("SaveGame: %s (%s) changed its save state without SaveGame.mark_dirty" % [path, key.get_file()])


static func _private(state: Variant) -> Variant:
	if state is Dictionary:
		return (state as Dictionary).duplicate(true)
	if state is Array:
		return (state as Array).duplicate(true)
	return state
