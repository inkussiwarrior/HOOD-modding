class_name BedZones
extends RefCounted

## Where a look at a bed lands. Split at [constant SPLIT_SHARE] of the lying
## height: the top (mattress, blanket, headboard) sits / sleeps
## ([Couch]), the lower part (the frame under the mattress, the gap by the
## floor) searches under the bed when that bed has a stash
## ([ApartmentStash], built by [BuildingInterior]). The top box stops at the
## model's sides ([constant TOP_PAD] 0) and rises [constant TOP_RISE] over its
## highest point; the lower box reaches [constant UNDER_PAD] past the
## footprint. So the line between the two is the split height on the bed's
## own side: a look at the side under it (even steeply down from close by)
## meets the lower box first, a look at the mattress or above meets the top
## box first. Math only: the BuildingInterior tool script uses it.

const SPLIT_SHARE := 0.6
## The split never sits higher over the floor than this: a mesh-read lying
## height can be a bunk's upper deck or a canopy (bed2.glb reads ~1.7 m).
const SPLIT_MAX := 0.42
const TOP_PAD := 0.0
const UNDER_PAD := 0.24
## The top box reaches this far over the model's highest point.
const TOP_RISE := 0.2


## [top, under] boxes in the bed's own space for a model box [param box] whose
## lying surface is at [param mattress_y].
static func zones(box: AABB, mattress_y: float) -> Array[AABB]:
	var floor_y := box.position.y
	var split := floor_y + minf(clampf(mattress_y - floor_y, 0.2, maxf(box.size.y, 0.2)) * SPLIT_SHARE,
		SPLIT_MAX)
	var top_from := Vector3(box.position.x - TOP_PAD, split, box.position.z - TOP_PAD)
	var top_to := Vector3(box.end.x + TOP_PAD, maxf(box.end.y, split + 0.3) + TOP_RISE,
		box.end.z + TOP_PAD)
	var under_from := Vector3(box.position.x - UNDER_PAD, floor_y - 0.05, box.position.z - UNDER_PAD)
	var under_to := Vector3(box.end.x + UNDER_PAD, split, box.end.z + UNDER_PAD)
	return [AABB(top_from, top_to - top_from), AABB(under_from, under_to - under_from)]
