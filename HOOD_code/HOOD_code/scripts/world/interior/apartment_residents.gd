class_name ApartmentResidents
extends Node

## Server: who lives in a [BuildingInterior]'s flats, and their bodies.
##
## Occupancy and temper are rolled once per session per flat. Bodies follow
## the street pedestrians' streaming rules: they appear when a player comes
## within [constant SPAWN_GAP] of the hollow (with the interior awake, so the
## floors collide), hide past their cull range, and idle ones are freed once
## every player is past [constant DESPAWN_GAP]. Someone who is fighting,
## fleeing or calling the cops stays until they calm down. A resident who dies
## leaves the flat empty for the rest of the session.

const Resident := preload("res://scripts/npc/resident_npc.gd")
const SCENE := "res://scenes/npc/resident_npc.tscn"
const KIND := &"resident"
const TICK := 0.5
const SPAWN_GAP := 22.0
const DESPAWN_GAP := 34.0
const CULL_RANGE := 30.0
## Live residents across every building, so a dense block cannot flood the host.
const GLOBAL_CAP := 14
## Share of residents per temper: run and call the cops, shoot, stab.
const COWARD_SHARE := 0.55
const SHOOTER_SHARE := 0.2

static var _live: Array = []

var _building: BuildingInterior
var _flats: Array[Dictionary] = []
var _wait := 0.0


func setup(building: BuildingInterior) -> void:
	_building = building
	_wait = randf() * TICK
	# Residents are the host's: a client's copy of every furnished building
	# had a per-frame callback that only ever returned.
	set_process(NetUtil.is_server(self))
	for i in building.apartment_count():
		var lives := randf() < building.occupancy
		var roll := randf()
		var temper := Resident.Temper.COWARD
		if roll >= COWARD_SHARE + SHOOTER_SHARE:
			temper = Resident.Temper.STABBER
		elif roll >= COWARD_SHARE:
			temper = Resident.Temper.SHOOTER
		_flats.append({"lives": lives, "temper": temper, "body": null, "dead": false})


## A story flat ([Story.wake_stash_resident]) always has someone home,
## unless they already died this session.
func force_lives(apt: int) -> void:
	if apt >= 0 and apt < _flats.size() and not bool(_flats[apt]["dead"]):
		_flats[apt]["lives"] = true


func _process(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0:
		return
	_wait += TICK
	if not NetUtil.is_server(self) or _building == null or not NpcNav.is_ready():
		return
	var gap := _building.player_gap()
	var awake := _building.is_interior_active()
	_reap()
	if not awake or gap > DESPAWN_GAP:
		_despawn_idle()
		return
	if gap <= SPAWN_GAP:
		_spawn_one()


func _reap() -> void:
	for i in _flats.size():
		var flat := _flats[i]
		var held: Variant = flat["body"]
		if held == null:
			continue
		if not is_instance_valid(held) or (held as Node).is_queued_for_deletion():
			flat["body"] = null
			_prune_live()
		elif bool((held as Node).call("is_dead")):
			flat["dead"] = true
		elif _building.is_flat_owned(i) \
				or (_kept_empty(i) and not bool((held as Node).call("is_busy"))):
			(held as Node).queue_free()
			_live.erase(held)
			flat["body"] = null


func _despawn_idle() -> void:
	for flat: Dictionary in _flats:
		var held: Variant = flat["body"]
		if held == null or not is_instance_valid(held):
			continue
		var body := held as Node
		if bool(body.call("is_dead")):
			continue
		if bool(body.call("is_busy")):
			continue
		body.queue_free()
		_live.erase(body)
		flat["body"] = null


## One body per tick, like the street director's spawn budget.
func _spawn_one() -> void:
	_prune_live()
	if _live.size() >= GLOBAL_CAP:
		return
	for i in _flats.size():
		var flat := _flats[i]
		if not flat["lives"] or flat["dead"] or flat["body"] != null:
			continue
		if _kept_empty(i):
			continue
		var body := _spawn(i, flat)
		if body == null:
			return
		flat["body"] = body
		_live.append(body)
		return


## Owned by the family, or the tenant is locked out while a Door Locksmith
## job pins the flat's door ([method Jobs.flat_locked_out]): nobody spawns
## there (no one comes home through the lobby) and an idle tenant goes.
func _kept_empty(apt: int) -> bool:
	return _building.is_flat_owned(apt) or Jobs.flat_locked_out(_building, apt)


func _spawn(apt: int, flat: Dictionary) -> Node:
	var start := _pick_start(apt)
	var at: Vector3 = start["at"]
	if at == Vector3.INF:
		return null
	var extra := {
		"home": String(_building.get_path()),
		"apt": apt,
		"temper": int(flat["temper"]),
		"start": int(start["routine"]),
		"spot": int(start.get("spot", -1)),
		"cull": CULL_RANGE,
	}
	return WorldRuntime.spawn_npc(KIND, at, 3.0, SCENE, CharacterVisual.random_model_path(),
		NodePath(), 0.0, extra)


## Night: mostly in bed. Day: on the couch, pottering about, or just getting
## home through the lobby.
func _pick_start(apt: int) -> Dictionary:
	var beds := _building.apartment_beds(apt)
	var seats := _building.apartment_seats(apt)
	var night := Resident.is_night()
	var roll := randf()
	if not beds.is_empty() and ((night and roll < 0.8) or (not night and roll < 0.08)):
		var bed := randi() % beds.size()
		return {"routine": Resident.Routine.SLEEP, "spot": bed, "at": _floor_near(beds[bed]["sides"])}
	if not night and roll < 0.2 and _building.apartment_doors(apt).size() > 0:
		var lobby := _building.lobby_points()
		if not lobby.is_empty():
			return {"routine": Resident.Routine.ARRIVE,
				"at": _on_mesh(lobby[randi() % lobby.size()])}
	if not seats.is_empty() and roll < 0.62:
		var seat := randi() % seats.size()
		return {"routine": Resident.Routine.SIT, "spot": seat, "at": _floor_near(seats[seat]["sides"])}
	var cells := _building.apartment_points(apt)
	if cells.is_empty():
		return {"at": Vector3.INF}
	return {"routine": Resident.Routine.IDLE, "at": _on_mesh(cells[randi() % cells.size()])}


func _floor_near(points: PackedVector3Array) -> Vector3:
	for p: Vector3 in points:
		var at := _on_mesh(p)
		if at != Vector3.INF:
			return at
	return Vector3.INF


func _on_mesh(at: Vector3) -> Vector3:
	var near := NpcNav.closest_point_cached(at + Vector3.UP * 0.2)
	if Vector2(near.x - at.x, near.z - at.z).length() > 1.4 or absf(near.y - at.y) > 0.5:
		return Vector3.INF
	return near


static func _prune_live() -> void:
	var keep: Array = []
	for body: Variant in _live:
		if is_instance_valid(body) and not (body as Node).is_queued_for_deletion():
			keep.append(body)
	_live = keep


func _exit_tree() -> void:
	for flat: Dictionary in _flats:
		var held: Variant = flat["body"]
		if held != null and is_instance_valid(held):
			_live.erase(held)
	_prune_live()
