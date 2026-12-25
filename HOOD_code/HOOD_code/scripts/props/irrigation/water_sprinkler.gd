class_name WaterSprinkler
extends StaticBody3D

## Sprinkler frame: a square-tube box between a grow light stand's legs, under
## the lamp ([member ItemData.rim_of] `canabis_light`, [method
## CanabisLight.rim_pose]: the light's own pose, [constant
## CanabisLight.FRAME_AT] up), with four sprinkler heads (`Model/Nozzle_0..3`)
## pointing down at the pot. One per light; wall lamps take none. Its
## `WaterPort` ([CircuitNode] kind `water`, on `Model/PipeInlet`, two pipes:
## one in, one on to the next frame) is wet while every pipe back to a powered
## water pump with water in its tank is joined ([CircuitNet]). Wet, the host
## pours [constant WATER_PER_SPRAY] into every pot under its light every
## [constant SPRAY_SECONDS] ([method CanabisLight.over_pot], [method
## CanabisPot.server_add_water]), paid from the feeding pump's tank ([method
## WaterPump.server_draw]), and every peer plays a short spray from each head
## (a few big soft puffs, [constant SPRAY_SHADER]), from the wet state it
## worked out itself from the synced pipes, power and tank levels. Dry,
## nothing runs: no timer, no process.
##
## It rides its light ([constant WorldRuntime.RIDES_GROUP], [method
## ride_host]): a build-mode move of the light carries it, taking the light
## down (destroy, RMB pick-up) hands it back with the light and refunds its
## pipes. Its use volume is one box per bar, head and the inlet, ranked over
## the pot's and plant's ([member Interactable.interact_priority] 1), so a
## grown plant under it never takes the aim off the frame.

const ITEM_ID := &"water_sprinkler"
const GROUP := &"water_sprinkler"
const NOZZLES := 4
## Seconds between sprays while water flows, and before the first one.
const SPRAY_SECONDS := 3.0
const FIRST_SPRAY := 0.5
## Water (0-100, the pot's scale) one spray pours into each pot under the
## light: a dry pot is full in 30 s.
const WATER_PER_SPRAY := 10.0
## How long one spray pours.
const POUR_SECONDS := 0.9
## Spray puffs alive at once per head and each one's flight: 8 over 0.55 s is
## about 15 a second per head, each a soft blob of water opening from about 10
## to 30 cm as it falls.
const DROPS_PER_NOZZLE := 8
const DROP_LIFETIME := 0.55
## A puff's quad (m) and the look on it: chunky alpha-faded value noise in a
## pale water blue, unshaded, no shadows (shared by every frame).
const DROP_SIZE := 0.2
const SPRAY_SHADER := preload("res://shaders/water_spray.gdshader")
## A drop reaches the soil this far into its flight.
const DROP_FALL := 0.45
const DROP_GRAVITY := 6.0
## Where the drops land: a pot's soil (its `PlantPoint`) over its origin.
const SOIL_HEIGHT := 0.56
## Where frames sat up their stand before the mount moved down to [constant
## CanabisLight.FRAME_AT]: a frame loaded from such a save goes back onto its
## light's mount ([method _remount_legacy]).
const LEGACY_FRAME_AT := 2.4

## Water reaches this frame (every peer works it out from the pipes).
var flowing := false
## Sprays played on this peer (smoke).
var sprays := 0
## Water poured into pots on the host (smoke).
var poured := 0.0
var _timer: Timer
var _fx: Array[GPUParticles3D] = []

## Full scans of the lights by [method ride_host] (smoke, bench: a build
## ghost or a placement must not run one per frame on the map).
static var ride_scans := 0
static var _drop_mesh: QuadMesh
static var _drop_process: ParticleProcessMaterial


func _ready() -> void:
	collision_layer = 16
	collision_mask = 0
	if has_meta(&"build_ghost"):
		return
	add_to_group(PlacedProp.GROUP)
	add_to_group(GROUP)
	add_to_group(WorldRuntime.RIDES_GROUP)
	set_meta(&"prop_item_id", ITEM_ID)
	_timer = Timer.new()
	_timer.name = "SprayTimer"
	_timer.one_shot = true
	add_child(_timer)
	_timer.timeout.connect(_spray)
	# Water may have reached the port before this ran (it is ready first).
	var port := water_port()
	var wet := flowing or (port != null and port.wet)
	flowing = false
	if wet:
		set_water_flowing(true)
	_remount_legacy.call_deferred()


func water_port() -> CircuitNode:
	return get_node_or_null(^"WaterPort") as CircuitNode


## The grow light this frame is mounted on (its [code]rim_pose[/code] is this
## spot), or null. Found from where it stands, so it holds through save,
## load, late joins and moves without a stored link.
func ride_host() -> Node3D:
	if not is_inside_tree():
		return null
	ride_scans += 1
	var item := ItemDB.get_item(ITEM_ID)
	var group := item.rim_of if item != null and item.rim_of != &"" else CanabisIds.GROUP_LIGHT
	var best: Node3D = null
	var best_d := BuildController.RIM_MATCH
	var at := global_position
	for node: Node in get_tree().get_nodes_in_group(group):
		var host := node as Node3D
		if host == null:
			continue
		# A grow light's mount lies [method CanabisLight.rim_reach] from its
		# origin: one further off than that plus the match is not this frame's
		# (the same answer as its pose, without working the pose out).
		var lamp := host as CanabisLight
		if lamp != null and absf(lamp.global_position.distance_to(at) - lamp.rim_reach()) > best_d + 0.001:
			continue
		if host.has_meta(&"build_ghost") or host.is_queued_for_deletion() \
				or not host.has_method(&"rim_pose"):
			continue
		var d := (host.call(&"rim_pose", global_position) as Transform3D).origin.distance_to(global_position)
		if d <= best_d:
			best_d = d
			best = host
	return best


## Host, once after it spawns: a frame saved at the old mount height
## ([constant LEGACY_FRAME_AT]) on a light moves down onto that light's mount
## ([method WorldRuntime.move_placed]: every peer, late joiners and the save).
func _remount_legacy() -> void:
	if not is_inside_tree() or not NetUtil.is_server(self) or ride_host() != null:
		return
	for node: Node in get_tree().get_nodes_in_group(CanabisIds.GROUP_LIGHT):
		var lamp := node as CanabisLight
		if lamp == null or lamp.has_meta(&"build_ghost") or lamp.is_queued_for_deletion() or not lamp.takes_rim():
			continue
		var old := lamp.global_position + lamp.global_basis.orthonormalized().y * LEGACY_FRAME_AT
		if old.distance_to(global_position) <= BuildController.RIM_MATCH 				and not BuildController.rim_taken(get_tree(), ItemDB.get_item(ITEM_ID), lamp, self):
			WorldRuntime.move_placed(self, lamp.rim_pose(global_position))
			return


func light() -> CanabisLight:
	return ride_host() as CanabisLight


## Every pot standing under this frame's light ([method CanabisLight.over_pot]),
## lit or not.
func pots() -> Array[CanabisPot]:
	var out: Array[CanabisPot] = []
	var lamp := light()
	if lamp == null:
		return out
	# Far pots out on distance first ([method CanabisLight.cover_reach]).
	var from := lamp.global_position
	var reach := lamp.cover_reach()
	reach *= reach
	for node: Node in get_tree().get_nodes_in_group(CanabisIds.GROUP_POT):
		var pot := node as CanabisPot
		if pot != null and pot.is_inside_tree() and pot.global_position.distance_squared_to(from) <= reach \
				and not pot.has_meta(&"build_ghost") and not pot.is_queued_for_deletion() and lamp.over_pot(pot):
			out.append(pot)
	return out


## The hover line on its port ([method CircuitNode._prompt]).
func status_text() -> String:
	if pots().is_empty():
		return "No pot"
	return "Watering" if flowing else "No water"


## Every peer, from [method CircuitNode.apply_water]: sprays start or stop.
func set_water_flowing(on: bool) -> void:
	if on == flowing:
		return
	flowing = on
	if _timer == null:
		return
	if on:
		_timer.start(FIRST_SPRAY)
	else:
		_timer.stop()


func _spray() -> void:
	if not flowing:
		return
	_timer.start(SPRAY_SECONDS)
	var targets := pots()
	if targets.is_empty():
		return
	if NetUtil.is_server(self):
		# The pump the water comes from pays for every pot it fills.
		var pump := CircuitNet.water_source_of(water_port())
		var tank := pump.get_parent() as WaterPump if pump != null else null
		for pot: CanabisPot in targets:
			var want := minf(WATER_PER_SPRAY, 100.0 - pot.water)
			if want < 0.05:
				continue
			var give := tank.server_draw(want) if tank != null else want
			if give > 0.0 and pot.server_add_water(give):
				poured += give
	sprays += 1
	_play_spray(targets)


## Local look only: drops fall from every head onto the soil of the pot
## nearest it, with a soft hiss. Nothing on a headless host.
func _play_spray(targets: Array[CanabisPot]) -> void:
	if DisplayServer.get_name() == "headless":
		return
	if _fx.is_empty():
		for i in NOZZLES:
			var fx := _make_fx()
			fx.name = "Spray%d" % i
			add_child(fx)
			_fx.append(fx)
	for i in NOZZLES:
		var nozzle := get_node_or_null("Model/Nozzle_%d" % i) as Node3D
		var fx := _fx[i]
		if nozzle == null:
			continue
		var from := nozzle.global_position
		var target := targets[0]
		for pot: CanabisPot in targets:
			if pot.global_position.distance_squared_to(from) < target.global_position.distance_squared_to(from):
				target = pot
		_aim_fx(fx, from, target.global_position + Vector3.UP * SOIL_HEIGHT)
		fx.restart()
		fx.emitting = true
	get_tree().create_timer(POUR_SECONDS).timeout.connect(_stop_fx)
	Sfx.play_at(&"water_spray", self, -14.0, randf_range(0.92, 1.08), 12.0)


func _stop_fx() -> void:
	for fx: GPUParticles3D in _fx:
		if is_instance_valid(fx):
			fx.emitting = false


## Points [param fx]'s -Z along the throw that lands a drop on [param soil]
## [constant DROP_FALL] s after it leaves [param from] under [constant
## DROP_GRAVITY], at that speed.
static func _aim_fx(fx: GPUParticles3D, from: Vector3, soil: Vector3) -> void:
	var v := (soil - from + Vector3.UP * (0.5 * DROP_GRAVITY * DROP_FALL * DROP_FALL)) / DROP_FALL
	var up := Vector3.FORWARD if absf(v.normalized().dot(Vector3.UP)) > 0.98 else Vector3.UP
	fx.global_transform = Transform3D(Basis.looking_at(v, up), from)
	var process := fx.process_material as ParticleProcessMaterial
	process.initial_velocity_min = v.length() * 0.92
	process.initial_velocity_max = v.length() * 1.06


func _make_fx() -> GPUParticles3D:
	warm_spray_look()
	var fx := GPUParticles3D.new()
	fx.amount = DROPS_PER_NOZZLE
	fx.lifetime = DROP_LIFETIME
	fx.one_shot = false
	fx.emitting = false
	fx.local_coords = false
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.visibility_aabb = AABB(Vector3(-1.0, -1.0, -2.6), Vector3(2.0, 2.0, 2.8))
	# Each head tunes its own drop speed to its pot.
	fx.process_material = _drop_process.duplicate()
	fx.draw_pass_1 = _drop_mesh
	return fx


## Builds the shared spray look once (the puff quad with its shader material,
## the throw) and touches its RIDs, so the shader compiles during the world's
## load and not on the first spray.
static func warm_spray_look() -> void:
	if _drop_mesh != null:
		return
	_drop_mesh = QuadMesh.new()
	_drop_mesh.size = Vector2(DROP_SIZE, DROP_SIZE)
	var mat := ShaderMaterial.new()
	mat.shader = SPRAY_SHADER
	_drop_mesh.material = mat
	_drop_process = ParticleProcessMaterial.new()
	_drop_process.direction = Vector3(0.0, 0.0, -1.0)
	_drop_process.spread = 12.0
	_drop_process.gravity = Vector3(0.0, -DROP_GRAVITY, 0.0)
	_drop_process.scale_min = 0.85
	_drop_process.scale_max = 1.15
	# Puffs open up as they fall and fade out on the soil.
	var grow := Curve.new()
	grow.add_point(Vector2(0.0, 0.6))
	grow.add_point(Vector2(1.0, 1.3))
	var grow_tex := CurveTexture.new()
	grow_tex.curve = grow
	_drop_process.scale_curve = grow_tex
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.7, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 1.0), Color(1, 1, 1, 0.8), Color(1, 1, 1, 0.0)])
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	_drop_process.color_ramp = ramp
	mat.get_rid()
	_drop_process.get_rid()
