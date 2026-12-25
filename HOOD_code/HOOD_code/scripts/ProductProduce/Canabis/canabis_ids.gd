class_name CanabisIds
extends Object

const POT := &"canabis_pot_empty"
const SOIL := &"canabis_soil"
const SEED := &"canabis_seed"
const JERRY := &"canabis_jerrycan"
const LIGHT := &"canabis_light"
const GROWN := &"canabis_grown"
const DRY := &"canabis_dry"
const RACK := &"canabis_dry_rack"
const JAR_EMPTY := &"canabis_jar_empty"
const JAR_FULL := &"canabis_jar_full"
const PACKAGING := &"canabis_packaging_station"

const GROUP_POT := &"canabis_pot"
const GROUP_LIGHT := &"canabis_light"
const GROUP_RACK := &"canabis_dry_rack"
const GROUP_PACKAGING := &"canabis_packaging"

const WATER_PER_STAGE := 25.0
const WATER_PER_SEC := 28.0
const POTS_PER_CAN := 3.0
const LIGHT_WATTS := 500
const DRY_YIELD_MIN := 5
const DRY_YIELD_MAX := 8
const STAGE_MAX := 4
const DRY_PER_JAR := 5
const JAR_LIMIT := 6
## Packaging station: real seconds to fill one jar.
const JAR_SECONDS := 5.0
## One-time tip after the household's first packaged jar ([TutorialScript.TIPS]).
const FIRST_JAR_TIP := &"first_jar"


## Converts inspector hours into GameState.clock() days.
static func hours_to_clock(hours: float) -> float:
	return maxf(hours, 0.05) / 24.0
