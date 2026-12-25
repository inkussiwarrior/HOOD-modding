class_name TrashChute
extends Area3D

## The hopper at the trash facility. A [TrashBag] resting or falling inside
## (never while someone still holds it) is taken by the server, which reports
## `trash_dumped` to [Gangs]. jobs.n3t pays the Trash Collector per bag from
## that event.

const GROUP := &"trash_chute"


func _ready() -> void:
	add_to_group(GROUP)
	collision_layer = 0
	collision_mask = WorldProp.BODY_LAYER
	monitoring = true
	monitorable = false
	set_physics_process(NetUtil.is_server(self))


func _physics_process(_delta: float) -> void:
	# Turned on at load under the title screen's offline peer; a client that
	# joined has nothing to do here.
	if not NetUtil.is_server(self):
		set_physics_process(false)
		return
	for body: Node3D in get_overlapping_bodies():
		var bag := body as TrashBag
		if bag == null or bag.net_carried_by != 0 or not bag.server_dump():
			continue
		Gangs.report(&"trash_dumped", {"pays": bag.pays,
			"peer": int(bag.get_meta(&"last_carrier", 0)), "at": global_position})
		if multiplayer.multiplayer_peer == null:
			_dump_fx()
		else:
			_dump_fx.rpc()


@rpc("authority", "call_local", "unreliable")
func _dump_fx() -> void:
	Sfx.play_at(&"destroy", self, -4.0, randf_range(0.8, 1.0))
