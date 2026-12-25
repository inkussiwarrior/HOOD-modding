class_name SkateBoardStats
extends Resource

## How one board rides and where its parts are ([member ItemData.board], every
## RIDE item has one; a RIDE item without falls back to [method street]).
## [SkateController] reads the riding numbers when the rider steps on;
## [CharacterVisual.set_skate_board] puts [member board_scene] under the feet
## (every peer, from the held item), lifts the rider by the deck height and
## sizes the lean; [SkateTrail] leaves from [member wheel_x] /
## [member wheel_z]. The defaults are the street deck (`skateboard`).

## Deck top under the soles of the street deck the skate clips were made on
## (m). A deck higher or lower than this lifts or drops the rider.
const REFERENCE_DECK_TOP := 0.093

@export_group("Speed")
## Pushing fades out toward this (m/s); downhill can go past it, up to
## [member downhill_speed].
@export var top_speed := 12.0
## m/s^2 while the pushing foot is on the street, times
## (1 - (speed / top_speed)^[member SkateController.push_curve]).
@export var push_force := 11.0
@export var downhill_speed := 15.0
## Rolling friction (m/s^2) and air drag (per (m/s)^2): soft wheels roll
## further, long boards glide.
@export var roll_decel := 0.2
@export var drag := 0.003
## S drags a foot (m/s^2).
@export var brake_decel := 4.5

@export_group("Steering (rad/s)")
@export var turn_rate := 1.85
## At [member top_speed].
@export var turn_rate_fast := 0.9
## Standing still the rider kick-turns on the spot.
@export var turn_still := 1.5
## Share of the carving lean ([constant CharacterVisual.SKATE_ROLL],
## [constant CharacterVisual.SKATE_TWIST]) the rider shows at full steer.
@export_range(0.0, 2.0, 0.05) var lean := 1.0

@export_group("Jump")
## Take-off speed (m/s) of a tapped ollie and of a full charge.
@export var ollie_min := 3.4
@export var ollie_max := 5.4

@export_group("Board")
## The board under the feet (nose at +Z, origin on the ground midway between
## the axles). Empty: the street deck
## ([constant CharacterVisual.SKATE_BOARD_SCENE]).
@export var board_scene: PackedScene
## Wheel contacts: x of the pairs, z of the two axles (m).
@export var wheel_x := 0.083
@export var wheel_z := 0.21
## Deck top where the feet stand (m over the ground).
@export var deck_top := REFERENCE_DECK_TOP


static var _street: SkateBoardStats


## The street deck's numbers (a RIDE item without stats).
static func street() -> SkateBoardStats:
	if _street == null:
		_street = SkateBoardStats.new()
	return _street


## How far the rider stands above the street deck's height (m).
func deck_lift() -> float:
	return deck_top - REFERENCE_DECK_TOP
