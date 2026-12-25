class_name BilliardTable
extends StaticBody3D

## Placeable pool table with a shared, free-for-all game of billiards.
##
## E joins the table: the cue goes in your hands and you can walk around it.
## RMB (or LMB) aims. Only one player at a time may hold the aim lock, and
## nobody may take it while balls are still rolling. There are no turns.
##
## Physics is [BilliardSim], not engine bodies. The server owns the result:
## it steps the sim, streams a few corrections while balls roll, and sends a
## reliable snapshot when everything stops. Every peer also steps the same
## shot locally so balls stay smooth between packets, and the shooter
## predicts their own strike.

const PropMesh := preload("res://scripts/props/prop_finish.gd")
const LocalControl := preload("res://scripts/props/billiards/billiard_local_control.gd")

const CUE_ITEM_ID := &"billiard_cue"
const CUE_TIP_LOCAL := 0.9924
const SYNC_INTERVAL := 0.125
const PRUNE_INTERVAL := 0.5
const LOCK_TIMEOUT := 45.0
const LEAVE_DISTANCE := 6.0
const RERACK_DELAY := 1.6
const DROP_TIME := 0.45
const CUE_TILT_DEGREES := 7.0
const STROKE_HOLD := 0.5
const VIS_RANGE := 32.0
const MAX_SOUNDS_PER_TICK := 4

@export var model_scene: PackedScene
@export var cue_scene: PackedScene
@export var item_id: StringName = &"billiard_table"
@export var furniture_name: String = "Billiard Table"
## 0.62 turns the imported mesh into a real 8 ft table (79 cm cloth,
## 11 cm corner pockets) that matches the real-size cue.
@export_range(0.3, 1.5, 0.01) var table_scale: float = 0.62

var sim: BilliardSim
var participants := PackedInt32Array()
## Peer currently aiming / shooting. 0 = table free.
var lock_peer := 0

var _ghost := false
var _seq := 0
var _shot_id := 0
var _predicting := false
var _sync_left := 0.0
var _prune_left := 0.0
var _lock_since := 0.0
var _rerack_left := -1.0
var _rng := RandomNumberGenerator.new()
var _interact: Interactable
var _local: Node

var _ball_nodes: Array[MeshInstance3D] = []
var _ball_basis: Array[Basis] = []
var _prev := PackedVector2Array()
var _cur := PackedVector2Array()
var _offset := PackedVector2Array()
var _drop_t := PackedFloat32Array()
var _drop_from := PackedVector2Array()
var _hidden_mask := 0

var _aim_cue: Node3D
var _aim_known := false
var _aim_angle := 0.0
var _aim_pull := 0.0
var _aim_spin := Vector2.ZERO
var _view_angle := 0.0
var _view_pull := 0.0
var _local_aim := false
var _stroke_t := -1.0
var _stroke_from := 0.0
var _stroke_time := 0.1
var _stroke_angle := 0.0
var _stroke_spin := Vector2.ZERO
var _stroke_ball := Vector2.ZERO


func _ready() -> void:
	add_to_group(&"placed_prop")
	add_to_group(&"billiard_table")
	set_meta(&"prop_item_id", item_id)
	collision_layer = 16
	collision_mask = 0
	_rng.randomize()
	sim = BilliardSim.new(table_scale)
	_mount_model()
	_build_collision()
	_build_balls()
	_build_aim_cue()
	_add_interactable()
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))
	_snap_visuals()
	set_physics_process(false)
	set_process(true)
	tree_exiting.connect(_on_tree_exiting)
	call_deferred("_post_ready")


## The build ghost instances this scene too. Network setup waits a frame so
## the preview (tagged build_ghost right after _ready) never talks to anyone.
func _post_ready() -> void:
	if has_meta(&"build_ghost") or not is_inside_tree():
		_ghost = true
		set_process(false)
		set_physics_process(false)
		return
	if not NetUtil.is_server(self):
		_rpc_state_please.rpc_id(NetUtil.SERVER_ID)


# --------------------------------------------------------------------------
# Build
# --------------------------------------------------------------------------

func _mount_model() -> void:
	var model := get_node_or_null(^"Model") as Node3D
	if model == null and model_scene != null:
		model = model_scene.instantiate() as Node3D
		model.name = "Model"
		add_child(model)
	if model == null:
		return
	model.scale = Vector3.ONE * table_scale
	PropMesh.flatten(model)
	for node: Node in model.find_children("*", "MeshInstance3D", true, false):
		(node as MeshInstance3D).visibility_range_end = 70.0


func _build_collision() -> void:
	if has_node(^"Shape"):
		return
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var box := BoxShape3D.new()
	box.size = Vector3(sim.outer_half.x * 2.0, sim.rail_top_y, sim.outer_half.y * 2.0)
	col.shape = box
	col.position.y = sim.rail_top_y * 0.5
	add_child(col)


func _build_balls() -> void:
	var root := Node3D.new()
	root.name = "Balls"
	add_child(root)
	var look := RandomNumberGenerator.new()
	look.seed = 7919
	var up := Basis(Vector3(0.0, 0.0, 1.0), PI * 0.5)
	for i in BilliardSim.BALLS:
		var mi := MeshInstance3D.new()
		mi.name = "Ball_%d" % i
		mi.mesh = BilliardBallArt.mesh()
		mi.material_override = BilliardBallArt.material(i)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = VIS_RANGE
		root.add_child(mi)
		_ball_nodes.append(mi)
		_ball_basis.append(Basis(Vector3.UP, look.randf() * TAU) * up)
	_offset.resize(BilliardSim.BALLS)
	_drop_t.resize(BilliardSim.BALLS)
	_drop_from.resize(BilliardSim.BALLS)
	_drop_t.fill(-1.0)


func _build_aim_cue() -> void:
	_aim_cue = Node3D.new()
	_aim_cue.name = "TableCue"
	add_child(_aim_cue)
	var model: Node3D
	if cue_scene != null:
		model = cue_scene.instantiate() as Node3D
	if model == null:
		var mi := MeshInstance3D.new()
		var rod := CylinderMesh.new()
		rod.top_radius = 0.006
		rod.bottom_radius = 0.016
		rod.height = 1.47
		mi.mesh = rod
		mi.material_override = RetroStyle.material(Color(0.55, 0.36, 0.18))
		mi.rotation.x = PI * 0.5
		mi.position.z = 0.735
		_aim_cue.add_child(mi)
	else:
		model.name = "Cue"
		model.transform = Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(0.0, 0.0, CUE_TIP_LOCAL))
		PropMesh.flatten(model)
		_aim_cue.add_child(model)
	for node: Node in _aim_cue.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = VIS_RANGE
	_aim_cue.visible = false


func _add_interactable() -> void:
	_interact = Interactable.new()
	_interact.name = "Interactable"
	_interact.display_name = furniture_name
	_interact.verb = "Play"
	_interact.max_distance = 2.6
	_interact.visual_root_path = ^"../Model"
	_interact.punch_on_interact = false
	_interact.prompt_provider = _prompt
	_interact.info_provider = func(p: Node) -> bool: return lock_peer != 0 and not (p is Player and (p as Player).peer_id == lock_peer)
	add_child(_interact)
	var length := sim.outer_half.x * 2.0
	for k in 3:
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(length / 3.0 + 0.1, sim.rail_top_y + 0.3, sim.outer_half.y * 2.0 + 0.2)
		col.shape = box
		col.position = Vector3((float(k) - 1.0) * length / 3.0, (sim.rail_top_y + 0.3) * 0.5, 0.0)
		_interact.add_child(col)
	_interact.refresh_visuals()
	_interact.interacted.connect(_on_interacted)


func _prompt(_player: Node) -> String:
	if lock_peer != 0:
		return "Billiards  ·  %s is shooting" % _peer_name(lock_peer)
	return "Play Billiards"


# --------------------------------------------------------------------------
# Queries used by the local controller
# --------------------------------------------------------------------------

func ball_center_y() -> float:
	return sim.cloth_y + BilliardSim.BALL_RADIUS


func cue_ball_local() -> Vector2:
	return _visual_pos(BilliardSim.CUE)


func cue_ball_world() -> Vector3:
	var p := cue_ball_local()
	return to_global(Vector3(p.x, ball_center_y(), p.y))


func local_dir_to_world(d: Vector2) -> Vector3:
	return (global_basis * Vector3(d.x, 0.0, d.y)).normalized()


func world_dir_to_angle(dir: Vector3) -> float:
	var local := global_basis.inverse() * dir
	return atan2(local.z, local.x)


func table_point_to_world(p: Vector2, y: float = 0.0) -> Vector3:
	return to_global(Vector3(p.x, y, p.y))


func is_moving() -> bool:
	return sim.moving


func local_peer() -> int:
	if multiplayer.multiplayer_peer == null:
		return NetUtil.SERVER_ID
	return multiplayer.get_unique_id()


func lock_holder_name() -> String:
	return _peer_name(lock_peer)


## Mouse look from the local Player. True = the table used it.
func consume_look(relative: Vector2) -> bool:
	return _local != null and bool(_local.call(&"consume_look", relative))


## Mouse buttons / wheel from the local Player while at the table.
func consume_button(event: InputEventMouseButton) -> bool:
	return _local != null and bool(_local.call(&"consume_button", event))


# --------------------------------------------------------------------------
# Local requests (from BilliardLocalControl / Player)
# --------------------------------------------------------------------------

func request_leave() -> void:
	var me := local_peer()
	if NetUtil.is_server(self):
		_server_leave(me)
		return
	_rpc_leave.rpc_id(NetUtil.SERVER_ID)
	var rest := participants.duplicate()
	var at := rest.find(me)
	if at >= 0:
		rest.remove_at(at)
	_apply_roster(rest, 0 if lock_peer == me else lock_peer)


func request_lock(want: bool) -> void:
	if NetUtil.is_server(self):
		_server_lock(local_peer(), want)
	else:
		_rpc_lock.rpc_id(NetUtil.SERVER_ID, want)


func request_rack() -> void:
	if NetUtil.is_server(self):
		_server_rack(local_peer())
	else:
		_rpc_rack.rpc_id(NetUtil.SERVER_ID)


## Local aim pose for the table cue. Sent on to the server by the caller.
func set_local_aim(active: bool, angle: float = 0.0, pull: float = 0.0,
		spin: Vector2 = Vector2.ZERO) -> void:
	_local_aim = active
	if active:
		_aim_angle = angle
		_aim_pull = pull
		_aim_spin = spin
		_view_angle = angle
		_view_pull = pull
		_aim_known = true
	_wake()


func send_aim(angle: float, pull: float, spin: Vector2) -> void:
	if NetUtil.is_server(self):
		_server_aim(local_peer(), angle, pull, spin)
	else:
		_rpc_aim.rpc_id(NetUtil.SERVER_ID, angle, pull, spin)


## Strike. Returns false when the shot cannot be taken right now.
func local_shoot(angle: float, speed: float, tip: Vector2) -> bool:
	var me := local_peer()
	if lock_peer != me or sim.moving or sim.is_pocketed(BilliardSim.CUE):
		return false
	var shot := BilliardSim.shot_from(Vector2.from_angle(angle), speed, tip)
	var v: Vector2 = shot[0]
	var w: Vector2 = shot[1]
	var s: float = shot[2]
	_play_cue_hit(v.length())
	if NetUtil.is_server(self):
		_server_shoot(me, v, w, s)
		return true
	_predicting = true
	var before := _visual_positions()
	sim.apply_shot(v, w, s)
	_blend_from(before)
	_rpc_shoot.rpc_id(NetUtil.SERVER_ID, v, w, s)
	_wake()
	return true


## Cue stroke on the table cue. [param from_pull] is where the tip starts.
func play_stroke(angle: float, from_pull: float, spin: Vector2, power: float) -> void:
	_stroke_angle = angle
	_stroke_from = from_pull
	_stroke_spin = spin
	_stroke_time = lerpf(0.16, 0.06, clampf(power, 0.0, 1.0))
	_stroke_t = 0.0
	_stroke_ball = _visual_pos(BilliardSim.CUE)
	_wake()


func stroke_time() -> float:
	return _stroke_time


# --------------------------------------------------------------------------
# Server: roster and lock guard
# --------------------------------------------------------------------------

func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null or not NetUtil.is_server(self):
		return
	_server_join(p.peer_id)


func _server_join(peer: int) -> void:
	if participants.has(peer):
		return
	var p := NetUtil.player_for_peer(peer)
	if p == null or p.is_dead() or p.is_in_vehicle():
		return
	for node: Node in get_tree().get_nodes_in_group(&"billiard_table"):
		var other := node as BilliardTable
		if other != null and other != self and other.participants.has(peer):
			other._server_leave(peer)
	participants.append(peer)
	_broadcast_roster()
	if peer == local_peer():
		Sfx.play_ui(&"ui_click", -14.0)


func _server_leave(peer: int) -> void:
	var at := participants.find(peer)
	if at < 0 and lock_peer != peer:
		return
	if at >= 0:
		participants.remove_at(at)
	if lock_peer == peer:
		lock_peer = 0
	_broadcast_roster()


func _server_lock(peer: int, want: bool) -> void:
	if not want:
		if lock_peer == peer:
			lock_peer = 0
			_broadcast_roster()
		return
	var reason := ""
	if not participants.has(peer):
		reason = "Step up to the table first."
	elif lock_peer != 0 and lock_peer != peer:
		reason = "%s is shooting." % _peer_name(lock_peer)
	elif sim.moving:
		reason = "Wait for the balls to stop."
	elif sim.is_pocketed(BilliardSim.CUE):
		reason = "The cue ball is being respotted."
	if not reason.is_empty():
		_reply_lock(peer, false, reason)
		return
	var changed := lock_peer != peer
	lock_peer = peer
	_lock_since = _now()
	_aim_known = false
	if changed:
		_broadcast_roster()
	_reply_lock(peer, true, "")


func _server_aim(peer: int, angle: float, pull: float, spin: Vector2) -> void:
	if peer != lock_peer:
		return
	pull = clampf(pull, -0.05, 0.5)
	spin = spin.limit_length(1.0)
	if peer != local_peer():
		_apply_aim_view(peer, angle, pull, spin)
	if _has_net():
		for other: int in multiplayer.get_peers():
			if other != peer:
				_rpc_aim_view.rpc_id(other, peer, angle, pull, spin)


func _server_shoot(peer: int, v: Vector2, w: Vector2, s: float) -> void:
	if peer != lock_peer or sim.moving or sim.is_pocketed(BilliardSim.CUE):
		_tell(peer, "Shot refused.")
		if peer != local_peer():
			_send_full(peer)
		return
	var shot_v := v.limit_length(BilliardSim.MAX_SPEED)
	var before := sim.pos.duplicate()
	var mask := sim.pocketed
	if peer != local_peer():
		var old := _visual_positions()
		sim.apply_shot(shot_v, w, s)
		_blend_from(old)
		_start_remote_stroke(peer, shot_v.length())
	else:
		sim.apply_shot(shot_v, w, s)
	_shot_id += 1
	_seq += 1
	lock_peer = 0
	_sync_left = SYNC_INTERVAL
	if _has_net():
		_rpc_shot.rpc(_seq, _shot_id, peer, before, mask, shot_v, w, s)
	_broadcast_roster()
	_wake()


func _server_rack(peer: int) -> void:
	if lock_peer != 0 and lock_peer != peer:
		_tell(peer, "%s is shooting." % _peer_name(lock_peer))
		return
	if sim.moving:
		_tell(peer, "Wait for the balls to stop.")
		return
	_rerack_left = -1.0
	sim.rack(BilliardSim.random_order(_rng))
	_broadcast_rest("%s racked the balls." % _peer_name(peer))


func _server_rest() -> void:
	sim.settle()
	var note := ""
	if sim.is_pocketed(BilliardSim.CUE):
		sim.respot(BilliardSim.CUE, sim.head_spot())
		note = "Scratch. Cue ball is back on the spot."
	if sim.object_balls_left() == 0:
		_rerack_left = RERACK_DELAY
		note = "Table cleared!"
	_broadcast_rest(note)


func _server_prune() -> void:
	var changed := false
	var center := global_position
	for i in range(participants.size() - 1, -1, -1):
		var peer := participants[i]
		var p := NetUtil.player_for_peer(peer)
		var gone := p == null or p.is_dead() or p.is_in_vehicle()
		if not gone:
			var off := p.global_position - center
			off.y = 0.0
			gone = off.length() > LEAVE_DISTANCE
		if gone:
			participants.remove_at(i)
			changed = true
	if lock_peer != 0:
		if not participants.has(lock_peer):
			lock_peer = 0
			changed = true
		elif _now() - _lock_since > LOCK_TIMEOUT:
			_tell(lock_peer, "Took too long. The table is free again.")
			lock_peer = 0
			changed = true
	if changed:
		_broadcast_roster()


func _broadcast_roster() -> void:
	_apply_roster(participants.duplicate(), lock_peer)
	if _has_net():
		_rpc_roster.rpc(participants, lock_peer)
	_wake()


func _broadcast_rest(note: String) -> void:
	_seq += 1
	_predicting = false
	_refresh_pockets(false)
	_snap_visuals()
	if _has_net():
		_rpc_rest.rpc(_seq, _shot_id, sim.pos, sim.pocketed, note)
	if not note.is_empty() and participants.has(local_peer()):
		UIManager.toast(note, UIManager.ToastKind.INFO, 2.4)
	_wake()


func _reply_lock(peer: int, granted: bool, reason: String) -> void:
	if peer == local_peer():
		_on_lock_reply(granted, reason)
	elif _has_net():
		_rpc_lock_reply.rpc_id(peer, granted, reason)


func _send_full(peer: int) -> void:
	if not _has_net() or peer == local_peer():
		return
	_rpc_full.rpc_id(peer, _seq, _shot_id, participants, lock_peer, sim.tick, sim.pos,
		sim.vel, sim.roll, sim.side, sim.pocketed, _aim_angle, _aim_pull, _aim_spin,
		_aim_known and lock_peer != 0)


func _server_send_sync() -> void:
	_seq += 1
	if _has_net():
		_rpc_sync.rpc(_seq, _shot_id, sim.tick, sim.pos, sim.vel, sim.roll, sim.side, sim.pocketed)


# --------------------------------------------------------------------------
# RPC: client -> server
# --------------------------------------------------------------------------

@rpc("any_peer", "call_remote", "reliable")
func _rpc_state_please() -> void:
	if not NetUtil.is_server(self):
		return
	_send_full(multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func _rpc_leave() -> void:
	if NetUtil.is_server(self):
		_server_leave(multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func _rpc_lock(want: bool) -> void:
	if NetUtil.is_server(self):
		_server_lock(multiplayer.get_remote_sender_id(), want)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _rpc_aim(angle: float, pull: float, spin: Vector2) -> void:
	if NetUtil.is_server(self):
		_server_aim(multiplayer.get_remote_sender_id(), angle, pull, spin)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_shoot(v: Vector2, w: Vector2, s: float) -> void:
	if NetUtil.is_server(self):
		_server_shoot(multiplayer.get_remote_sender_id(), v, w, s)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_rack() -> void:
	if NetUtil.is_server(self):
		# Only from someone at the table.
		var sender := multiplayer.get_remote_sender_id()
		var player := NetUtil.player_for_peer(sender)
		if player == null or player.global_position.distance_to(global_position) > 8.0:
			return
		_server_rack(sender)


# --------------------------------------------------------------------------
# RPC: server -> clients
# --------------------------------------------------------------------------

@rpc("authority", "call_remote", "reliable")
func _rpc_roster(list: PackedInt32Array, lock: int) -> void:
	_apply_roster(list, lock)


@rpc("authority", "call_remote", "reliable")
func _rpc_lock_reply(granted: bool, reason: String) -> void:
	_on_lock_reply(granted, reason)


@rpc("authority", "call_remote", "unreliable_ordered")
func _rpc_aim_view(peer: int, angle: float, pull: float, spin: Vector2) -> void:
	if peer == local_peer():
		return
	_apply_aim_view(peer, angle, pull, spin)


@rpc("authority", "call_remote", "reliable")
func _rpc_shot(seq: int, shot_id: int, shooter: int, before: PackedVector2Array,
		mask: int, v: Vector2, w: Vector2, s: float) -> void:
	var me := local_peer()
	if shooter != me:
		_start_remote_stroke(shooter, v.length())
	if seq <= _seq:
		_shot_id = maxi(_shot_id, shot_id)
		_predicting = false
		return
	_seq = seq
	_shot_id = shot_id
	if shooter == me and _predicting:
		_predicting = false
		return
	_predicting = false
	var old := _visual_positions()
	sim.load_state(before, mask)
	sim.apply_shot(v, w, s)
	_blend_from(old)
	_refresh_pockets(true)
	_wake()


@rpc("authority", "call_remote", "unreliable_ordered")
func _rpc_sync(seq: int, shot_id: int, at_tick: int, p: PackedVector2Array,
		v: PackedVector2Array, w: PackedVector2Array, s: PackedFloat32Array, mask: int) -> void:
	if seq <= _seq:
		return
	_seq = seq
	_shot_id = shot_id
	_predicting = false
	_adopt(p, mask, v, w, s, at_tick, true)


@rpc("authority", "call_remote", "reliable")
func _rpc_rest(seq: int, shot_id: int, p: PackedVector2Array, mask: int, note: String) -> void:
	if seq <= _seq:
		return
	_seq = seq
	_shot_id = shot_id
	_predicting = false
	_adopt(p, mask, PackedVector2Array(), PackedVector2Array(), PackedFloat32Array(), 0, false)
	if not note.is_empty() and participants.has(local_peer()):
		UIManager.toast(note, UIManager.ToastKind.INFO, 2.4)


@rpc("authority", "call_remote", "reliable")
func _rpc_full(seq: int, shot_id: int, list: PackedInt32Array, lock: int, at_tick: int,
		p: PackedVector2Array, v: PackedVector2Array, w: PackedVector2Array,
		s: PackedFloat32Array, mask: int, angle: float, pull: float, spin: Vector2,
		aim_known: bool) -> void:
	_seq = seq
	_shot_id = shot_id
	_predicting = false
	_adopt(p, mask, v, w, s, at_tick, false)
	_hidden_mask = sim.pocketed
	_drop_t.fill(-1.0)
	_apply_roster(list, lock)
	if aim_known and lock != 0:
		_apply_aim_view(lock, angle, pull, spin)


@rpc("authority", "call_remote", "reliable")
func _rpc_toast(text: String) -> void:
	UIManager.toast(text, UIManager.ToastKind.INFO, 2.2)


# --------------------------------------------------------------------------
# Shared state application
# --------------------------------------------------------------------------

func _apply_roster(list: PackedInt32Array, lock: int) -> void:
	var old_lock := lock_peer
	participants = list
	lock_peer = lock
	if lock_peer != old_lock:
		_aim_known = false
	var tree := get_tree()
	if tree != null:
		for node: Node in tree.get_nodes_in_group(&"player"):
			var p := node as Player
			if p == null:
				continue
			if participants.has(p.peer_id):
				p.set_billiards_state(self, p.peer_id != lock_peer)
			elif p.billiards_table == self:
				p.set_billiards_state(null, true)
	var me := local_peer()
	if participants.has(me):
		_ensure_local()
	elif _local != null:
		_drop_local()
	if _local != null:
		_local.call(&"on_roster", lock_peer)
	_wake()


func _apply_aim_view(peer: int, angle: float, pull: float, spin: Vector2) -> void:
	if peer != lock_peer:
		return
	if not _aim_known:
		_view_angle = angle
		_view_pull = pull
	_aim_angle = angle
	_aim_pull = pull
	_aim_spin = spin
	_aim_known = true
	_wake()


func _on_lock_reply(granted: bool, reason: String) -> void:
	if _local != null:
		_local.call(&"on_lock_reply", granted, reason)
	elif not granted and not reason.is_empty():
		UIManager.toast(reason, UIManager.ToastKind.WARN, 2.0)


func _adopt(p: PackedVector2Array, mask: int, v: PackedVector2Array, w: PackedVector2Array,
		s: PackedFloat32Array, at_tick: int, fast_forward: bool) -> void:
	var old := _visual_positions()
	var local_tick := sim.tick
	var was_moving := sim.moving
	sim.record_events = false
	sim.load_state(p, mask, v, w, s, at_tick)
	if fast_forward and was_moving and local_tick > at_tick:
		var n := mini(local_tick - at_tick, 120)
		for i in n:
			if not sim.moving:
				break
			sim.step()
	sim.record_events = true
	_blend_from(old)
	_refresh_pockets(true)
	_wake()


func _ensure_local() -> void:
	if _local != null or _ghost:
		return
	var player := UIManager.local_player as Player
	if player == null:
		return
	_local = LocalControl.new()
	_local.name = "LocalControl"
	add_child(_local)
	_local.call(&"setup", self, player)


func _drop_local() -> void:
	if _local == null:
		return
	_local.call(&"shutdown")
	_local.queue_free()
	_local = null
	_local_aim = false


func _on_tree_exiting() -> void:
	_drop_local()
	var tree := get_tree()
	if tree == null:
		return
	for node: Node in tree.get_nodes_in_group(&"player"):
		var p := node as Player
		if p != null and p.billiards_table == self:
			p.set_billiards_state(null, true)


# --------------------------------------------------------------------------
# Simulation tick
# --------------------------------------------------------------------------

func _wake() -> void:
	if _ghost or not is_inside_tree():
		return
	set_process(true)
	if _needs_physics():
		set_physics_process(true)


func _needs_physics() -> bool:
	if sim.moving:
		return true
	if NetUtil.is_server(self):
		return not participants.is_empty() or lock_peer != 0 or _rerack_left > 0.0
	return false


func _physics_process(delta: float) -> void:
	if _ghost:
		set_physics_process(false)
		return
	_prev = _cur.duplicate()
	if sim.moving:
		sim.advance(delta)
		_cur = sim.pos.duplicate()
		_handle_events()
		if NetUtil.is_server(self):
			_sync_left -= delta
			if not sim.moving:
				_server_rest()
			elif _sync_left <= 0.0:
				_sync_left = SYNC_INTERVAL
				_server_send_sync()
		set_process(true)
	if NetUtil.is_server(self):
		_prune_left -= delta
		if _prune_left <= 0.0:
			_prune_left = PRUNE_INTERVAL
			_server_prune()
		if _rerack_left > 0.0 and not sim.moving:
			_rerack_left -= delta
			if _rerack_left <= 0.0:
				_rerack_left = -1.0
				sim.rack(BilliardSim.random_order(_rng))
				_broadcast_rest("Fresh rack.")
	if not _needs_physics():
		set_physics_process(false)


func _handle_events() -> void:
	var sounds := 0
	for ev: Array in sim.events:
		var kind: int = ev[0]
		var ball: int = ev[1]
		var strength: float = ev[2]
		match kind:
			BilliardSim.Event.POCKET:
				_start_drop(ball)
				if sounds < MAX_SOUNDS_PER_TICK:
					sounds += 1
					Sfx.play_at(&"billiard_pocket", _ball_nodes[ball], -8.0, randf_range(0.9, 1.1), 18.0)
			BilliardSim.Event.BALL_HIT:
				if strength > 0.04 and sounds < MAX_SOUNDS_PER_TICK:
					sounds += 1
					var vol := lerpf(-30.0, -4.0, clampf(strength / 3.0, 0.0, 1.0))
					Sfx.play_at(&"billiard_click", _ball_nodes[ball], vol, randf_range(0.92, 1.1), 20.0)
			BilliardSim.Event.CUSHION_HIT:
				if strength > 0.12 and sounds < MAX_SOUNDS_PER_TICK:
					sounds += 1
					var vol := lerpf(-30.0, -10.0, clampf(strength / 3.0, 0.0, 1.0))
					Sfx.play_at(&"billiard_cushion", _ball_nodes[ball], vol, randf_range(0.9, 1.1), 16.0)
	sim.events.clear()


func _play_cue_hit(speed: float) -> void:
	var vol := lerpf(-24.0, -6.0, clampf(speed / BilliardSim.MAX_SPEED, 0.0, 1.0))
	Sfx.play_at(&"billiard_cue", _ball_nodes[BilliardSim.CUE], vol, randf_range(0.95, 1.05), 18.0)


# --------------------------------------------------------------------------
# Visuals
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _ghost:
		set_process(false)
		return
	var busy := sim.moving or _local != null
	var frac := Engine.get_physics_interpolation_fraction() if sim.moving else 1.0
	var decay := exp(-12.0 * delta)
	var y := ball_center_y()
	for i in BilliardSim.BALLS:
		var node := _ball_nodes[i]
		if _drop_t[i] >= 0.0:
			busy = true
			_tick_drop(i, delta, y)
			continue
		if (_hidden_mask >> i) & 1 == 1:
			node.visible = false
			continue
		node.visible = true
		var p := _prev[i].lerp(_cur[i], frac) + _offset[i]
		if _offset[i].length_squared() > 1e-8:
			_offset[i] = _offset[i] * decay
			busy = true
		else:
			_offset[i] = Vector2.ZERO
		node.position = Vector3(p.x, y, p.y)
		var w := sim.roll[i]
		var spin := sim.side[i]
		if w.length_squared() > 1e-6 or absf(spin) > 1e-4:
			var b := _ball_basis[i]
			if w.length_squared() > 1e-6:
				var axis := Vector3(w.y, 0.0, -w.x).normalized()
				b = Basis(axis, w.length() * delta / BilliardSim.BALL_RADIUS) * b
			if absf(spin) > 1e-4:
				b = Basis(Vector3.UP, spin * delta / BilliardSim.BALL_RADIUS) * b
			_ball_basis[i] = b.orthonormalized()
		node.basis = _ball_basis[i]
	if _tick_table_cue(delta):
		busy = true
	if not busy:
		set_process(false)


func _visual_pos(i: int) -> Vector2:
	if _cur.size() != BilliardSim.BALLS:
		return sim.pos[i]
	var frac := Engine.get_physics_interpolation_fraction() if sim.moving else 1.0
	return _prev[i].lerp(_cur[i], frac) + _offset[i]


func _visual_positions() -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(BilliardSim.BALLS)
	for i in BilliardSim.BALLS:
		out[i] = _visual_pos(i)
	return out


func _snap_visuals() -> void:
	_cur = sim.pos.duplicate()
	_prev = _cur.duplicate()
	_offset.fill(Vector2.ZERO)
	_hidden_mask = sim.pocketed
	_wake()


## Keep the drawn balls where they were and let the offset ease them onto
## the corrected state. Big jumps (respots, racks) snap.
func _blend_from(old: PackedVector2Array) -> void:
	_cur = sim.pos.duplicate()
	_prev = _cur.duplicate()
	for i in BilliardSim.BALLS:
		var off := old[i] - _cur[i] if old.size() == BilliardSim.BALLS else Vector2.ZERO
		_offset[i] = off if off.length() < 0.25 else Vector2.ZERO


func _refresh_pockets(animate: bool) -> void:
	for i in BilliardSim.BALLS:
		var down := sim.is_pocketed(i)
		var hidden := (_hidden_mask >> i) & 1 == 1
		if down and not hidden and _drop_t[i] < 0.0:
			if animate:
				_start_drop(i)
			else:
				_hidden_mask |= 1 << i
		elif not down and (hidden or _drop_t[i] >= 0.0):
			_hidden_mask &= ~(1 << i)
			_drop_t[i] = -1.0
			_offset[i] = Vector2.ZERO


func _start_drop(i: int) -> void:
	if _drop_t[i] >= 0.0 or (_hidden_mask >> i) & 1 == 1:
		return
	_drop_from[i] = _visual_pos(i)
	_drop_t[i] = 0.0
	_offset[i] = Vector2.ZERO
	_wake()


func _tick_drop(i: int, delta: float, y: float) -> void:
	var node := _ball_nodes[i]
	var t := _drop_t[i] + delta
	if t >= DROP_TIME or not sim.is_pocketed(i):
		_drop_t[i] = -1.0
		if sim.is_pocketed(i):
			_hidden_mask |= 1 << i
			node.visible = false
		return
	_drop_t[i] = t
	var k := sim.pocket_of[i]
	var target := sim.pockets[k] if k >= 0 else _drop_from[i]
	var p := _drop_from[i].lerp(target, clampf(t / 0.14, 0.0, 1.0))
	var fall := minf(0.5 * BilliardSim.GRAVITY * t * t, sim.cloth_y * 0.24)
	node.visible = true
	node.position = Vector3(p.x, y - fall, p.y)


func _start_remote_stroke(peer: int, speed: float) -> void:
	if peer == local_peer():
		return
	var angle := _view_angle if _aim_known else _aim_angle
	play_stroke(angle, maxf(_view_pull, 0.04), _aim_spin, speed / BilliardSim.MAX_SPEED)
	_play_cue_hit(speed)


## Poses the cue that lies on the table while someone aims or strikes.
func _tick_table_cue(delta: float) -> bool:
	if _stroke_t >= 0.0:
		_stroke_t += delta
		var k := clampf(_stroke_t / maxf(_stroke_time, 0.01), 0.0, 1.0)
		var pull := lerpf(_stroke_from, -0.018, k * k)
		_pose_table_cue(_stroke_angle, pull, _stroke_spin, true)
		if _stroke_t >= _stroke_time + STROKE_HOLD:
			_stroke_t = -1.0
		return true
	var aiming := lock_peer != 0 and (_local_aim or (_aim_known and lock_peer != local_peer()))
	if not aiming:
		_aim_cue.visible = false
		return false
	if not _local_aim:
		var w := 1.0 - exp(-18.0 * delta)
		_view_angle = lerp_angle(_view_angle, _aim_angle, w)
		_view_pull = lerpf(_view_pull, _aim_pull, w)
	_pose_table_cue(_view_angle, _view_pull, _aim_spin, false)
	return true


func _pose_table_cue(angle: float, pull: float, spin: Vector2, from_stroke: bool) -> void:
	if sim.is_pocketed(BilliardSim.CUE) and not from_stroke:
		_aim_cue.visible = false
		return
	var d := Vector2.from_angle(angle)
	var d3 := Vector3(d.x, 0.0, d.y)
	var tilt := deg_to_rad(CUE_TILT_DEGREES)
	var fwd := (d3 * cos(tilt) + Vector3.DOWN * sin(tilt)).normalized()
	var c := _stroke_ball if from_stroke else _visual_pos(BilliardSim.CUE)
	var ball := Vector3(c.x, ball_center_y(), c.y)
	var right := d3.cross(Vector3.UP)
	var r := BilliardSim.BALL_RADIUS
	var contact := ball - d3 * r + right * (spin.x * r * 0.5) + Vector3.UP * (spin.y * r * 0.5)
	var tip := contact - fwd * (0.004 + pull)
	_aim_cue.transform = Transform3D(Basis.looking_at(fwd, Vector3.UP), tip)
	_aim_cue.visible = true


# --------------------------------------------------------------------------
# Save
# --------------------------------------------------------------------------

func to_save_state() -> Dictionary:
	var flat: Array = []
	for p: Vector2 in sim.pos:
		flat.append(snappedf(p.x, 0.0001))
		flat.append(snappedf(p.y, 0.0001))
	return {"balls": flat, "pocketed": sim.pocketed}


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	var d := data as Dictionary
	var flat: Variant = d.get("balls", [])
	if not (flat is Array) or (flat as Array).size() != BilliardSim.BALLS * 2:
		return
	var arr := flat as Array
	var p := PackedVector2Array()
	p.resize(BilliardSim.BALLS)
	for i in BilliardSim.BALLS:
		p[i] = Vector2(float(arr[i * 2]), float(arr[i * 2 + 1]))
	sim.load_state(p, int(d.get("pocketed", 0)))
	if sim.is_pocketed(BilliardSim.CUE):
		sim.respot(BilliardSim.CUE, sim.head_spot())
	if sim.object_balls_left() == 0:
		sim.rack(BilliardSim.default_order())
	_snap_visuals()


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

func _has_net() -> bool:
	return is_inside_tree() and multiplayer.multiplayer_peer != null \
		and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func _now() -> float:
	return Time.get_ticks_msec() * 0.001


func _peer_name(peer: int) -> String:
	var p := NetUtil.player_for_peer(peer)
	if p == null:
		return "Someone"
	return p.display_name


func _tell(peer: int, text: String) -> void:
	if peer == local_peer():
		UIManager.toast(text, UIManager.ToastKind.INFO, 2.2)
	elif _has_net():
		_rpc_toast.rpc_id(peer, text)
