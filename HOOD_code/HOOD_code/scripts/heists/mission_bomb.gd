class_name MissionBomb
extends Node3D

## A trunk bomb for the Rigged Cars mission ([MissionRunner], mode
## `bombs`). Every peer builds its own copy inside the rigged car's trunk
## (`<car>/Model/MissionBomb`, same path everywhere) from the replicated
## mission state, and frees it once the bomb is defused. The look is the
## trap bomb scene, instanced as a build-ghost so it never arms or triggers.
##
## Defusing: with the trunk open and the disarm device in hand, E opens the
## `defuse` mini-game (Contract 3: `bind(self)` then `UIManager.open`). The
## window reads [method defuse_seed] and, on success, calls
## [method request_defuse], which asks the host to disarm it. Without that
## window in the build the device clips the wire straight away.

const NODE_NAME := &"MissionBomb"
const TRAP_SCENE := "res://scenes/props/trap_bomb.tscn"
const DEVICE := &"disarm_device"
const DEFUSE_WINDOW := &"defuse"
## Metres from the car the host still accepts a defuse from.
const REACH := 4.5
## The trap bomb model is small for a trunk floor; a bit bigger reads.
const LOOK_SCALE := 1.35

## The car's node name on every peer (`tv_<id>`).
var car_name: String = ""
var seed_value: int = 0

var _car: Vehicle
var _area: Interactable
var _refresh_left := 0.0


## Every peer: put a bomb in [param car]'s trunk (no-op when one is there).
static func ensure_in(car: Vehicle, seed: int) -> MissionBomb:
	if car == null or not car.is_inside_tree():
		return null
	var host := car.get_node_or_null(^"Model") as Node3D
	if host == null:
		host = car
	var have := host.get_node_or_null(NodePath(String(NODE_NAME))) as MissionBomb
	if have != null:
		have.seed_value = seed
		return have
	var bomb := MissionBomb.new()
	bomb.name = NODE_NAME
	bomb.car_name = String(car.name)
	bomb.seed_value = seed
	bomb._car = car
	host.add_child(bomb)
	var trunk := car.trunk_storage()
	if trunk != null:
		var floor_at := trunk.global_transform * Vector3(0.0, -trunk.size.y * 0.5 + 0.02, 0.0)
		bomb.global_transform = Transform3D(trunk.global_basis.orthonormalized(), floor_at)
	else:
		bomb.global_position = car.global_position + Vector3.UP * 0.7 - car.global_basis.z * 2.2
	return bomb


## Every peer: the bomb in [param car], if any.
static func in_car(car: Node) -> MissionBomb:
	if car == null:
		return null
	var host := car.get_node_or_null(^"Model")
	if host == null:
		host = car
	return host.get_node_or_null(NodePath(String(NODE_NAME))) as MissionBomb


func _ready() -> void:
	if _car == null:
		_car = _find_car()
	var look_holder := Node3D.new()
	look_holder.name = "Look"
	# TrapBomb._ready returns early under a build ghost: the look, no trigger.
	look_holder.set_meta(&"build_ghost", true)
	add_child(look_holder)
	var packed := load(TRAP_SCENE) as PackedScene
	if packed != null:
		var look := packed.instantiate() as Node3D
		look.name = "Charge"
		# Look only: TrapBomb's own tick would arm a trigger and blow up on
		# whoever leans into the trunk.
		look.process_mode = Node.PROCESS_MODE_DISABLED
		look_holder.add_child(look)
		look.scale = Vector3.ONE * LOOK_SCALE
		if look is CollisionObject3D:
			(look as CollisionObject3D).collision_layer = 0
			(look as CollisionObject3D).collision_mask = 0
		_arm_led(look.get_node_or_null(^"Led") as MeshInstance3D)
	_build_area()
	_refresh()


## A live charge: the trap bomb's LED blinks red, like an armed trap.
func _arm_led(led: MeshInstance3D) -> void:
	if led == null:
		return
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = TrapBomb.LED_ARMED
	mat.emission_enabled = true
	mat.emission = TrapBomb.LED_ARMED
	mat.emission_energy_multiplier = 2.6
	led.material_override = mat
	var blink := create_tween().set_loops()
	blink.tween_callback(func() -> void: led.visible = true)
	blink.tween_interval(0.12)
	blink.tween_callback(func() -> void: led.visible = false)
	blink.tween_interval(0.9)


func _build_area() -> void:
	_area = Interactable.new()
	_area.name = "Interactable"
	_area.display_name = "Bomb"
	_area.verb = "Defuse"
	_area.max_distance = 2.6
	_area.interact_priority = 3
	_area.sound_on_interact = &""
	_area.punch_on_interact = false
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.5, 0.3, 0.5)
	shape.shape = box
	shape.position = Vector3(0.0, 0.12, 0.0)
	_area.add_child(shape)
	add_child(_area)
	_area.prompt_provider = _prompt
	_area.info_provider = func(player: Node) -> bool: return not _holds_device(player)


func _process(delta: float) -> void:
	_refresh_left -= delta
	if _refresh_left > 0.0:
		return
	_refresh_left = 0.25
	_refresh()


## Only reachable while the trunk lid is up (the chassis does not block the
## interact ray, so a shut lid would otherwise show the prompt through it).
func _refresh() -> void:
	if _area == null:
		return
	var open := _car != null and is_instance_valid(_car) and _car.net_trunk > 0.5
	_area.enabled = open


func _prompt(player: Node) -> String:
	if _holds_device(player):
		return "Defuse bomb"
	return "Bomb  ·  needs the disarm device"


static func _holds_device(player: Node) -> bool:
	return player is Player and (player as Player).held_item_id == DEVICE


## Contract 3: the puzzle layout. Same on every peer (the host rolled it).
func defuse_seed() -> int:
	return seed_value


## Contract 3: the mini-game was solved. Asks the host to disarm this bomb.
func request_defuse() -> void:
	if Heists != null and Heists.missions != null:
		Heists.missions.request_defuse(car_name)


## Local, the moment E is pressed ([method Interactable.activate_local]).
func activate_local(player: Node) -> void:
	if not _holds_device(player) or not _area.enabled:
		return
	var window := UIManager.find_window(DEFUSE_WINDOW)
	if window != null and window.has_method(&"bind"):
		window.call(&"bind", self)
		UIManager.open(DEFUSE_WINDOW)
		return
	# No defuse mini-game in this build: the device does the job alone.
	request_defuse()


func _find_car() -> Vehicle:
	var node := get_parent()
	while node != null and not (node is Vehicle):
		node = node.get_parent()
	return node as Vehicle
