class_name BulkOrder
extends RefCounted

## Bones's bulk jar order ([constant JOB]): the numbers, no state.
##
## Every in-game day he asks for [constant ASK_MIN]..[constant ASK_MAX] full
## jars ([method roll_ask], seeded off the day so every peer reads the same
## ask). Before shaking on it the player picks the count, from
## [constant FLOOR_PERCENT]% of his ask up to the ask ([method jar_range]), and
## he quotes a per-jar price for it ([method price]): before a push, under any street buyer's
## quote ([constant WeedClients.PRICE_MIN]), a little lower again the bigger
## the order, but one lump sum.
##
## Once a day the player may push for more ([method roll_push], seeded off the
## day like the ask, so a reload never rerolls it): he agrees
## ([constant PUSH_YES]: +[constant PUSH_RAISE] a jar), agrees but wants fewer
## jars ([constant PUSH_TRIM]: same raise, his top drops to
## [constant TRIM_PERCENT]% of the ask), or walks off for the day
## ([constant PUSH_WALK]).
##
## A taken order is due at the end of the next in-game day ([method due_at]).
## [Gangs] keeps the live terms and the push on the household save.

const JOB := &"kastel_dealer_bulk"
const CONTACT := &"kastel_dealer"
const JAR_ITEM := &"canabis_jar_full"

const ASK_MIN := 10
const ASK_MAX := 35
## The lowest count he still bothers with, as a percent of his ask (rounded up).
const FLOOR_PERCENT := 60
## Per jar at [constant ASK_MIN] and at [constant ASK_MAX]; straight line between.
const PRICE_TOP := 640
const PRICE_BOTTOM := 540
## Prices round to this many dollars.
const PRICE_STEP := 5

const PUSH_NONE := &""
const PUSH_YES := &"yes"
const PUSH_TRIM := &"trim"
const PUSH_WALK := &"walk"
## Percent chances of [constant PUSH_YES] and [constant PUSH_TRIM]; the rest walks.
const PUSH_YES_CHANCE := 50
const PUSH_TRIM_CHANCE := 30
const PUSH_RAISE := 0.15
## His top after a trimmed push, as a percent of the ask (rounded half up).
const TRIM_PERCENT := 70


## His ask for [param day]: same day, same number on every peer.
static func roll_ask(day: int) -> int:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("bones_bulk|%d" % maxi(day, 1))  # NO_TRANSLATE
	return rng.randi_range(ASK_MIN, ASK_MAX)


## How a push on [param day] goes: [constant PUSH_YES], [constant PUSH_TRIM]
## or [constant PUSH_WALK].
static func roll_push(day: int) -> StringName:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("bones_bulk|%d|push" % maxi(day, 1))  # NO_TRANSLATE
	var roll := rng.randi_range(0, 99)
	if roll < PUSH_YES_CHANCE:
		return PUSH_YES
	if roll < PUSH_YES_CHANCE + PUSH_TRIM_CHANCE:
		return PUSH_TRIM
	return PUSH_WALK


## Counts he takes for [param ask] after [param push]: x = least, y = most.
static func jar_range(ask: int, push: StringName = PUSH_NONE) -> Vector2i:
	ask = clampi(ask, ASK_MIN, ASK_MAX)
	var top := ask
	if push == PUSH_TRIM:
		@warning_ignore("integer_division")
		top = clampi((ask * TRIM_PERCENT + 50) / 100, ASK_MIN, ask)
	@warning_ignore("integer_division")
	var low := clampi((ask * FLOOR_PERCENT + 99) / 100, ASK_MIN, top)
	return Vector2i(low, top)


static func clamp_jars(jars: int, ask: int, push: StringName = PUSH_NONE) -> int:
	var span := jar_range(ask, push)
	return clampi(jars, span.x, span.y)


## Per jar for an order of [param jars], before any push.
static func base_price(jars: int) -> int:
	var t := float(clampi(jars, ASK_MIN, ASK_MAX) - ASK_MIN) / float(ASK_MAX - ASK_MIN)
	return _round_price(lerpf(PRICE_TOP, PRICE_BOTTOM, t))


## Per jar for [param jars] after [param push].
static func price(jars: int, push: StringName = PUSH_NONE) -> int:
	var each := float(base_price(jars))
	if push == PUSH_YES or push == PUSH_TRIM:
		each *= 1.0 + PUSH_RAISE
	return _round_price(each)


static func total(jars: int, push: StringName = PUSH_NONE) -> int:
	return jars * price(jars, push)


## [method GameState.clock] value an order taken at [param clock] is due:
## the end of the next in-game day.
static func due_at(clock: float) -> float:
	return floorf(maxf(clock, 0.0)) + 2.0


static func _round_price(value: float) -> int:
	return roundi(value / PRICE_STEP) * PRICE_STEP
