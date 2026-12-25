@tool
extends StaticBody3D

## Drinks vending machine. Built from primitives so it needs no model:
## a painted cabinet, a lit window with cans behind it, and a coin slot.
## E pays [member price] (coins first, the rest by card: [CardSellers]) and
## drops [member item] into the pockets.
## Front faces +Z.

const SIZE := Vector3(0.95, 1.95, 0.8)

@export var item: StringName = &"energy_drink"
@export var price := 6
@export var body_color := Color(0.72, 0.09, 0.1):
	set(value):
		body_color = value
		_queue_build()
@export var brand := "FIZZ":
	set(value):
		brand = value
		_queue_build()

var _built: Node3D
var _queued := false


func _ready() -> void:
	collision_layer = 1
	collision_mask = 0
	_build()
	if Engine.is_editor_hint():
		return
	var interact := Interactable.new()
	interact.name = "Interactable"
	interact.display_name = "%s Machine" % brand.capitalize()
	interact.verb = "Buy"
	interact.max_distance = 2.6
	interact.punch_on_interact = false
	interact.sound_on_interact = &"pickup"
	interact.prompt_provider = func(_p: Node) -> String:
		return "Buy %s (%s)" % [ItemDB.display_name(item), GameState.format_money(price)]
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(SIZE.x, 1.0, 0.5)
	col.shape = shape
	col.position = Vector3(0.0, 1.1, SIZE.z * 0.5)
	interact.add_child(col)
	add_child(interact)
	interact.interacted.connect(_on_interacted)


func _on_interacted(node: Node) -> void:
	var player := node as Player
	if player == null or player.inventory == null:
		return
	# Coins first; the card reader takes the rest from the family bank.
	var seller := CardSellers.SODA_MACHINE
	var split := GameState.pay_split(price, seller, player)
	if not bool(split["ok"]):
		_tell(player, GameState.pay_refusal(price, seller, player))
		return
	if not player.inventory.can_fit_all({item: 1}, {GameState.CASH_ID: int(split["cash"])}):
		_tell(player, Inventory.NO_ROOM_TEXT)
		return
	if not GameState.try_pay(price, seller, player):
		_tell(player, GameState.pay_refusal(price, seller, player))
		return
	var left := player.inventory.add(item, 1)
	if left > 0:
		GameState.refund_pay(price, split, player)
		_tell(player, Inventory.NO_ROOM_TEXT)
		return
	Sfx.play_at(&"place", self, -8.0, 1.3)


func _tell(player: Player, text: String) -> void:
	if player.is_local:
		UIManager.toast(text, UIManager.ToastKind.WARN, 2.0)
	elif multiplayer.multiplayer_peer != null:
		_rpc_tell.rpc_id(player.peer_id, text)


@rpc("authority", "call_remote", "reliable")
func _rpc_tell(text: String) -> void:
	UIManager.toast(text, UIManager.ToastKind.WARN, 2.0)


func _queue_build() -> void:
	if not is_inside_tree() or _queued:
		return
	_queued = true
	# A bound method, not a lambda: the engine drops it quietly if this node is
	# freed first (editor scene reloads), where a stale lambda logs an error.
	_run_queued_build.call_deferred()


func _run_queued_build() -> void:
	_queued = false
	_build()


func _build() -> void:
	if is_instance_valid(_built):
		_built.free()
	_built = Node3D.new()
	_built.name = "Built"
	add_child(_built)
	var paint := _mat(body_color, 0.45)
	var trim := _mat(Color(0.12, 0.12, 0.13), 0.6)
	_box(Vector3(SIZE.x, SIZE.y, SIZE.z - 0.04), Vector3(0, SIZE.y * 0.5, -0.02), paint)
	_box(Vector3(SIZE.x + 0.02, 0.08, SIZE.z + 0.02), Vector3(0, 0.04, 0), trim)
	# Lit window with three rows of cans.
	var glow := StandardMaterial3D.new()
	glow.albedo_color = Color(0.82, 0.9, 1.0)
	glow.emission_enabled = true
	glow.emission = Color(0.75, 0.86, 1.0)
	glow.emission_energy_multiplier = 0.9
	_box(Vector3(0.56, 1.1, 0.02), Vector3(-0.13, 1.2, SIZE.z * 0.5 - 0.02), glow)
	var can_colors := [Color(0.9, 0.15, 0.12), Color(0.15, 0.55, 0.9), Color(0.95, 0.8, 0.15), Color(0.25, 0.8, 0.35)]
	var can_mesh := CylinderMesh.new()
	can_mesh.top_radius = 0.035
	can_mesh.bottom_radius = 0.035
	can_mesh.height = 0.12
	can_mesh.radial_segments = 10
	for row in 3:
		for col in 5:
			var can := MeshInstance3D.new()
			can.mesh = can_mesh
			can.material_override = _mat(can_colors[(row + col) % can_colors.size()], 0.3)
			can.position = Vector3(-0.37 + col * 0.12, 0.82 + row * 0.33, SIZE.z * 0.5 - 0.06)
			can.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_built.add_child(can)
	# Button panel and coin slot.
	_box(Vector3(0.22, 0.7, 0.02), Vector3(0.33, 1.3, SIZE.z * 0.5 - 0.01), trim)
	for i in 4:
		var lit := _mat(Color(0.95, 0.75, 0.2), 0.3)
		lit.emission_enabled = true
		lit.emission = Color(0.95, 0.7, 0.2)
		lit.emission_energy_multiplier = 0.6
		_box(Vector3(0.12, 0.05, 0.02), Vector3(0.33, 1.52 - i * 0.1, SIZE.z * 0.5 + 0.005), lit)
	_box(Vector3(0.06, 0.02, 0.02), Vector3(0.33, 1.08, SIZE.z * 0.5 + 0.005), _mat(Color(0.02, 0.02, 0.02), 0.4))
	_box(Vector3(0.6, 0.18, 0.04), Vector3(-0.13, 0.36, SIZE.z * 0.5 - 0.01), _mat(Color(0.03, 0.03, 0.03), 0.5))
	var logo := Label3D.new()
	logo.text = brand
	logo.font_size = 96
	logo.pixel_size = 0.0028
	logo.outline_size = 12
	logo.modulate = Color(1, 0.96, 0.88)
	logo.outline_modulate = Color(0.25, 0.02, 0.02)
	logo.position = Vector3(0.0, 1.86 - 0.08, SIZE.z * 0.5 + 0.004)
	logo.double_sided = false
	_built.add_child(logo)
	if get_node_or_null(^"Shape") == null:
		var col := CollisionShape3D.new()
		col.name = "Shape"
		var shape := BoxShape3D.new()
		shape.size = SIZE
		col.shape = shape
		col.position = Vector3(0, SIZE.y * 0.5, 0)
		add_child(col)
	var light := OmniLight3D.new()
	light.light_color = Color(0.75, 0.86, 1.0)
	light.light_energy = 0.35
	light.omni_range = 1.6
	light.position = Vector3(0, 1.2, SIZE.z * 0.5 + 0.35)
	light.shadow_enabled = false
	_built.add_child(light)


func _box(size: Vector3, at: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = at
	_built.add_child(mi)


func _mat(color: Color, rough: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = rough
	return mat
