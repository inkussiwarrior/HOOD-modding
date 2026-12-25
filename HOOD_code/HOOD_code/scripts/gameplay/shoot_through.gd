class_name ShootThrough
extends RefCounted

## Bodies that bullets and eyes pass through while everything else still
## bumps into them: the chain-link metal fences and gates
## (`Fence_metalfence_*`, `Fence_metal_fence_gate_with_gate`, `Fence_gate` in
## `scenes/world/city/pieces/UrbanFences/`). Their roots are in [constant GROUP]
## and stay on the World layer, so players, NPCs, cars, props, loose items and
## thrown grenades collide with them as before. Only shot traces
## ([method Projectile._trace]: player, NPC and police rounds, predicted
## tracers) and sight / line-of-fire checks ([method NpcCombat.segment_clear],
## [method Npc._can_see_point]) step past them through [method ray].

const GROUP := &"shoot_through"
## Physics layer 12 "ShotBlock": a door panel that is open or swinging
## ([method SwingDoor._apply_panel_collision]) sits here instead of on the
## World layer, so it no longer pushes anyone but still stops shots and
## eyes. Only shot traces and sight / line-of-fire masks include it; no body
## masks it.
const DOOR_LAYER := 2048
## Fences one trace may step past before it stops on the next one.
const MAX_SKIPS := 6


static func is_see_through(collider: Variant) -> bool:
	var node := collider as Node
	return node != null and is_instance_valid(node) and node.is_in_group(GROUP)


## [method PhysicsDirectSpaceState3D.intersect_ray] that flies through
## [constant GROUP] bodies: the first hit that is not a see-through fence, or
## an empty Dictionary. Each fence passed is added to [param params]'s exclude.
static func ray(space: PhysicsDirectSpaceState3D, params: PhysicsRayQueryParameters3D) -> Dictionary:
	var hit := space.intersect_ray(params)
	var skips := 0
	while not hit.is_empty() and skips < MAX_SKIPS and is_see_through(hit.get("collider")):
		var skip := params.exclude
		skip.append(hit.get("rid") as RID)
		params.exclude = skip
		hit = space.intersect_ray(params)
		skips += 1
	return hit
