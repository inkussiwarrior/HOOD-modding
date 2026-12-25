class_name FpGrips
extends RefCounted

## How the first-person arms ([ArmsViewmodel]) hold food, drinks and jerry
## cans: which grip each item uses, the clips of each grip, the socket on the
## right hand and where the item sits in it. Clips and sockets come from
## `HOOD_WORKBENCH/fp_eatdrink` (fp_eatdrink_report.json, Godot space, the
## same convention as the cigarette's [constant ArmsViewmodel.CIG_SOCKETS]).
## Item transforms are fitted to real sizes (cans 6.7 cm, the bottle 7 cm, a
## donut 8.5 cm, a steak ~17 cm, the jerry can at 0.6) against the imported
## scene of the item's `hand_scene`. First person only: the third-person grip
## and the world keep their own scale.

enum Grip { NONE, DRINK, FOOD, FOOD_THICK, JERRYCAN }

const FPS := 30.0
const BONE := &"handIK.R"

## Clip key -> GLB (one action each, ArmsRig like Arms.glb).
const CLIP_FILES := {
	&"hold_drink": "res://assets/FirstPersonAnims/Arms/hold_drink.glb",
	&"drink": "res://assets/FirstPersonAnims/Arms/drink.glb",
	&"hold_food": "res://assets/FirstPersonAnims/Arms/hold_food.glb",
	&"eat": "res://assets/FirstPersonAnims/Arms/eat.glb",
	&"hold_food_thick": "res://assets/FirstPersonAnims/Arms/hold_food_thick.glb",
	&"eat_thick": "res://assets/FirstPersonAnims/Arms/eat_thick.glb",
	&"hold_jerrycan": "res://assets/FirstPersonAnims/Arms/hold_jerrycan.glb",
	&"pour_jerrycan": "res://assets/FirstPersonAnims/Arms/pour_jerrycan.glb",
}
## The loop while the item is held.
const HOLD_CLIP := {
	Grip.DRINK: &"hold_drink",
	Grip.FOOD: &"hold_food",
	Grip.FOOD_THICK: &"hold_food_thick",
	Grip.JERRYCAN: &"hold_jerrycan",
}
## One bite or one drink (starts and ends on the hold's first frame).
const USE_CLIP := {
	Grip.DRINK: &"drink",
	Grip.FOOD: &"eat",
	Grip.FOOD_THICK: &"eat_thick",
}
## `drink` gulps at 33 (and 48), `eat` / `eat_thick` bite over 27-31: the
## server eats the unit at this frame ([method Player._schedule_consume]).
const BITE_FRAME := {
	Grip.DRINK: 33.0,
	Grip.FOOD: 29.0,
	Grip.FOOD_THICK: 29.0,
}

## `pour_jerrycan` (1-126): lifted by 26, tipped from 44 to 78, back by 126.
## It is cut in three at load ([method ArmsViewmodel._sub_clip]): `pour_in`
## (1 to [constant POUR_LOOP_FROM]), `pour_loop` ([constant POUR_LOOP_FROM] to
## [constant POUR_LOOP_TO], its last [constant POUR_LOOP_BLEND] frames eased
## into the frames before the start so the wrap is seamless) and `pour_out`
## ([constant POUR_OUT_FROM] to the end).
const POUR_LOOP_FROM := 50.0
const POUR_LOOP_TO := 74.0
const POUR_LOOP_BLEND := 6
const POUR_OUT_FROM := 76.0
## `pour_in` (the lift and tip) and `pour_out` (the way back) play this many
## times their authored speed; the tipped loop keeps its own (Hot Fixes 0.14.18).
const POUR_TIP_SPEED := 2.0
## The spout is past 45 degrees from here: liquid flows (the server waits
## this long after a pour starts, [method pour_flow_delay]).
const POUR_FLOW_FRAME := 39.0
## A tap still tips the can for this long before it comes back.
const POUR_MIN_TIPPED := 0.3

## Sockets on [constant BONE] (bone space, Godot axes).
const SOCKETS := {
	## +Y the can's axis (up, the opening); origin on the axis mid-hand.
	Grip.DRINK: Transform3D(Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(0, -1, 0), Vector3(-0.0485, 0.092, 0)),
	## -Z toward the bite end, +Y toward the thumb; origin mid-pinch (1.6 cm).
	Grip.FOOD: Transform3D(Vector3(0, 0, 1), Vector3(-0.42262, -0.90631, 0), Vector3(0.90631, -0.42262, 0), Vector3(-0.05662, 0.13225, 0.025)),
	## +Y up (under the index / middle fingers), -Z the bite side; 5.5 cm grip.
	Grip.FOOD_THICK: Transform3D(Vector3(-0.90631, 0.42262, 0), Vector3(0.42262, 0.90631, 0), Vector3(0, 0, -1), Vector3(-0.04838, 0.14992, 0.025)),
	## The jerry can GLB's own axes; origin on the handle bar.
	Grip.JERRYCAN: Transform3D(Vector3(0, -1, 0), Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(-0.033, 0.08, 0)),
}

const _CAN := Transform3D(Vector3(0.64828, 0, 0), Vector3(0, 0.64828, 0), Vector3(0, 0, 0.64828), Vector3(0, -0.01037, 0))
const _STEAK := Transform3D(Vector3(0, 0, 0.93023), Vector3(0, 0.93023, 0), Vector3(-0.93023, 0, 0), Vector3(0.0126, 0.00338, -0.04276))
const _RIBEYE := Transform3D(Vector3(0, 0, -0.84), Vector3(0, 0.84, 0), Vector3(0.84, 0, 0), Vector3(0.01344, 0.00353, -0.04455))
const _PATTY := Transform3D(Vector3(0.8, 0, 0), Vector3(0, 0.8, 0), Vector3(0, 0, 0.8), Vector3(0, 0, -0.03))
const _DONUT := Transform3D(Vector3(0.81818, 0, 0), Vector3(0, 0.81818, 0), Vector3(0, 0, 0.81818), Vector3(0, 0, -0.02435))
const _JERRY := Transform3D(Vector3(0.6, 0, 0), Vector3(0, 0.6, 0), Vector3(0, 0, 0.6), Vector3(0, -0.2334, 0.066))

## Item -> [grip, its transform in the grip's socket]. Every food and drink
## is here (smoke `_test_fp_eat_drink`): round packaging (cans, jars, cups)
## and the fries carton take the drink grip, tall or thick food the thick one.
const ITEMS := {
	&"soda_can": [Grip.DRINK, _CAN],
	&"orangus_can": [Grip.DRINK, _CAN],
	&"energy_drink": [Grip.DRINK, _CAN],
	&"coffee": [Grip.DRINK, _CAN],
	&"water_bottle": [Grip.DRINK, Transform3D(Vector3(0.85564, 0, 0), Vector3(0, 0.85564, 0), Vector3(0, 0, 0.85564), Vector3(0, -0.01078, 0))],
	## Casino bottles: the body ~7 cm across like the water bottle, the top
	## as far over the hand as the water bottle's (21 cm bottles, held high).
	&"whisky": [Grip.DRINK, Transform3D(Vector3(0.85, 0, 0), Vector3(0, 0.85, 0), Vector3(0, 0, 0.85), Vector3(0, -0.1, 0))],
	&"champagne": [Grip.DRINK, Transform3D(Vector3(0.72, 0, 0), Vector3(0, 0.72, 0), Vector3(0, 0, 0.72), Vector3(0, -0.1035, 0))],
	&"zbrite": [Grip.DRINK, Transform3D(Vector3(0.8, 0, 0), Vector3(0, 0.8, 0), Vector3(0, 0, 0.8), Vector3(0, -0.011, 0))],
	&"soda_cup": [Grip.DRINK, Transform3D(Vector3(0.83333, 0, 0), Vector3(0, 0.83333, 0), Vector3(0, 0, 0.83333), Vector3(0, -0.07083, 0))],
	## Taller than the GLB in first person (a 7 cm stub otherwise).
	&"canned_beans": [Grip.DRINK, Transform3D(Vector3(0.50986, 0, 0), Vector3(0, 0.75, 0), Vector3(0, 0, 0.50986), Vector3(0, 0, 0))],
	&"can_tomatoes": [Grip.DRINK, Transform3D(Vector3(0.42949, 0, 0), Vector3(0, 0.56, 0), Vector3(0, 0, 0.42949), Vector3(0, -0.04984, 0))],
	## The fries carton upright, held like a cup.
	&"fries": [Grip.DRINK, Transform3D(Vector3(0.75, 0, 0), Vector3(0, 0.75, 0), Vector3(0, 0, 0.75), Vector3(0, -0.04, 0))],
	&"jar_jam": [Grip.DRINK, Transform3D(Vector3(0.85, 0, 0), Vector3(0, 0.85, 0), Vector3(0, 0, 0.85), Vector3(0, -0.056, 0))],
	&"donut": [Grip.FOOD, _DONUT],
	&"donut_chocolate": [Grip.FOOD, _DONUT],
	&"steak": [Grip.FOOD, _STEAK],
	&"steak_burnt": [Grip.FOOD, _STEAK],
	&"steak_cooked": [Grip.FOOD, _STEAK],
	&"steak_ribeye": [Grip.FOOD, _STEAK],
	&"steak_ribeye_burnt": [Grip.FOOD, _RIBEYE],
	&"steak_ribeye_cooked": [Grip.FOOD, _RIBEYE],
	&"burger_patty": [Grip.FOOD, _PATTY],
	&"burger_patty_burnt": [Grip.FOOD, _PATTY],
	&"raw_patty": [Grip.FOOD, _PATTY],
	&"pizza_slice": [Grip.FOOD, Transform3D(Vector3(0, 0, 0.91667), Vector3(0, 0.91667, 0), Vector3(-0.91667, 0, 0), Vector3(0, -0.00084, -0.10492))],
	&"pizza_whole": [Grip.FOOD, Transform3D(Vector3(0.45, 0, 0), Vector3(0, 0.45, 0), Vector3(0, 0, 0.45), Vector3(0, 0, -0.127))],
	&"snack_candy_bar": [Grip.FOOD, Transform3D(Vector3(0.68, 0, 0), Vector3(0, 0.68, 0), Vector3(0, 0, 0.68), Vector3(0, 0.00125, -0.04491))],
	&"snack_cookies": [Grip.FOOD, Transform3D(Vector3(0.62, 0, 0), Vector3(0, 0.62, 0), Vector3(0, 0, 0.62), Vector3(0, 0, -0.03))],
	&"burger": [Grip.FOOD_THICK, Transform3D(Vector3(0.56667, 0, 0), Vector3(0, 0.56667, 0), Vector3(0, 0, 0.56667), Vector3(0, -0.00284, -0.00349))],
	&"hotdog": [Grip.FOOD_THICK, Transform3D(Vector3(0, -0.75, 0), Vector3(0.75, 0, 0), Vector3(0, 0, 0.75), Vector3(-0.00064, -0.00049, 0.01851))],
	&"instant_noodles": [Grip.FOOD_THICK, Transform3D(Vector3(0.85, 0, 0), Vector3(0, 0.85, 0), Vector3(0, 0, 0.85), Vector3(0, 0.022, -0.02))],
	## A small loaf, end on like the hot dog, its depth between thumb and fingers.
	&"stale_bread": [Grip.FOOD_THICK, Transform3D(Vector3(0, 0, 0.5), Vector3(0.5, 0, 0), Vector3(0, 0.5, 0), Vector3(0, 0, 0.02))],
	&"gas_can": [Grip.JERRYCAN, _JERRY],
	&"canabis_jerrycan": [Grip.JERRYCAN, _JERRY],
}


## The grip [param id] is held with in first person ([enum Grip]).
static func grip_of(id: StringName) -> int:
	var row: Array = ITEMS.get(id, [])
	return int(row[0]) if not row.is_empty() else Grip.NONE


## Where the item's `hand_scene` sits in its grip's socket.
static func item_transform(id: StringName) -> Transform3D:
	var row: Array = ITEMS.get(id, [])
	return row[1] as Transform3D if not row.is_empty() else Transform3D.IDENTITY


## True for the grips that eat or drink ([constant USE_CLIP]).
static func is_consume_grip(grip: int) -> bool:
	return USE_CLIP.has(grip)


## Seconds from the click to the bite or gulp of [param id]'s clip; -1 when
## it has no eat / drink clip.
static func bite_seconds(id: StringName) -> float:
	var grip := grip_of(id)
	if not BITE_FRAME.has(grip):
		return -1.0
	return (float(BITE_FRAME[grip]) - 1.0) / FPS


## Seconds from the start of a pour to the first drop ([constant POUR_FLOW_FRAME]
## inside `pour_in`, at [constant POUR_TIP_SPEED]).
static func pour_flow_delay() -> float:
	return (POUR_FLOW_FRAME - 1.0) / FPS / POUR_TIP_SPEED
