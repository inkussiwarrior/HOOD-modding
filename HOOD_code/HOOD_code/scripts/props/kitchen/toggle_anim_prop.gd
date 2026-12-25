class_name ToggleAnimProp
extends StaticBody3D

## Placeable prop whose model has one open/close clip (the cash register
## drawer). E plays [member clip] forward to open and backward to close; the
## state replicates and saves.

@export var item_id: StringName = &""
@export var display_name: String = "Prop"
@export var clip: StringName = &"open"
@export var open_sound: StringName = &"money"

var is_open := false

var _anim: AnimationPlayer


func _ready() -> void:
	add_to_group(&"placed_prop")
	set_meta(&"prop_item_id", item_id)
	collision_layer = 16
	collision_mask = 0
	var model := get_node_or_null(^"Model")
	if model != null:
		for node: Node in model.find_children("*", "AnimationPlayer", true, false):
			_anim = node as AnimationPlayer
			break
	var interact := get_node_or_null(^"Interactable") as Interactable
	if interact != null:
		interact.display_name = display_name
		interact.punch_on_interact = false
		interact.prompt_provider = func(_p: Node) -> String:
			return Loc.verb_object("Close" if is_open else "Open", display_name)
		interact.interacted.connect(_on_interacted)
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))
	_pose(true)
	if not NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		_ask.call_deferred()


func _on_interacted(_player: Node) -> void:
	if not NetUtil.is_server(self):
		return
	_set_open(not is_open)
	if multiplayer.multiplayer_peer != null:
		_rpc_open.rpc(is_open)


@rpc("authority", "call_remote", "reliable")
func _rpc_open(open: bool) -> void:
	_set_open(open)


func _set_open(open: bool) -> void:
	is_open = open
	_pose(false)
	if open and open_sound != &"":
		Sfx.play_at(open_sound, self, -12.0)


func _pose(snap: bool) -> void:
	if _anim == null or not _anim.has_animation(clip):
		return
	if is_open:
		_anim.play(clip)
	else:
		_anim.play_backwards(clip)
	if snap:
		_anim.seek(_anim.current_animation_length if is_open else 0.0, true)


func to_save_state() -> Dictionary:
	return {"open": is_open}


func apply_save_state(data: Variant) -> void:
	if typeof(data) == TYPE_DICTIONARY:
		is_open = bool((data as Dictionary).get("open", false))


func _ask() -> void:
	if is_inside_tree() and multiplayer.multiplayer_peer != null:
		_rpc_ask.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_ask() -> void:
	if NetUtil.is_server(self):
		_rpc_state.rpc_id(multiplayer.get_remote_sender_id(), is_open)


@rpc("authority", "call_remote", "reliable")
func _rpc_state(open: bool) -> void:
	is_open = open
	_pose(true)
