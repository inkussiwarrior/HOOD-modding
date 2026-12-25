extends StaticBody3D

## The metal shelf in the Kastel HQ. Once a heist is planned on the computer,
## every connected player presses E here to flip READY / NOT READY. The run
## starts the moment the whole crew is ready.

const GROUP := &"heist_ready_shelf"

var _interact: Interactable


func _ready() -> void:
	add_to_group(GROUP)
	collision_layer = 16
	collision_mask = 0
	_interact = get_node_or_null(^"Interactable") as Interactable
	if _interact == null:
		return
	_interact.display_name = "Metal Shelf"
	_interact.verb = "Ready up"
	_interact.max_distance = 3.0
	_interact.visual_root_path = ^"../Visual"
	_interact.prompt_provider = _prompt
	_interact.info_provider = func(_p: Node) -> bool: return Heists == null or Heists.phase() != Heists.Phase.READY_CHECK
	_interact.sound_on_interact = &"ui_click"
	_interact.refresh_visuals()
	if not _interact.interacted.is_connected(_on_interacted):
		_interact.interacted.connect(_on_interacted)


func _prompt(player: Node) -> String:
	var p := player as Player
	if Heists == null or Heists.phase() != Heists.Phase.READY_CHECK:
		if Heists != null and Heists.is_running():
			return "Heist in progress"
		return "Plan a heist on the computer first"
	var ready := p != null and Heists.is_peer_ready(p.peer_id)
	var rows := Heists.ready_rows()
	var n := 0
	for row: Dictionary in rows:
		if bool(row.get("ready", false)):
			n += 1
	if ready:
		return "Unready  ·  %d/%d" % [n, rows.size()]
	return "Ready up  ·  %d/%d" % [n, rows.size()]


func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null or Heists == null:
		return
	Heists.server_toggle_ready(p)
