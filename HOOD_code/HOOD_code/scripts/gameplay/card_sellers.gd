class_name CardSellers
extends RefCounted

## Who takes a card: the one list every purchase path asks. A seller id in
## [constant CARD] lets the family bank ([member GameState.bank]) cover what
## pocket cash doesn't (cash first, the rest by card: [method GameState.try_pay]).
## Everyone else is cash only: the street does not take plastic.
##
## Seller ids are NPC archetypes ([member Npc.archetype]), shelf shops by
## kind ([method for_store]) and the fixed ids below for sales without a
## vendor. Cash only on purpose: [code]gun_vendor[/code] (and the
## [code]gunshop[/code] shelf kind), [code]blackmarket_vendor[/code], the
## [code]gardener[/code] (grow gear), [code]gaimania_zakaria[/code], dealers,
## fences, casino tables (stakes go on the felt) and cops taking a bribe.

## Car Pimp customs ([method CarMods.request_buy]).
const CAR_MODS := &"car_mods"
## Build mode SHOP in a home or an owned store ([method BuildController.server_buy_place]).
const BUILD_SHOP := &"build_shop"
## Street soda machines ([SodaMachine]).
const SODA_MACHINE := &"soda_machine"
## Coffee machines in shops, offices and garages ([CoffeeMachine]).
const COFFEE_MACHINE := &"coffee_machine"
## Phone TAXI fares ([method Taxi.server_ride]).
const TAXI := &"taxi"

## Legit counters. Anything not listed is cash only.
const CARD: Array[StringName] = [
	&"grocery_vendor", &"gas_vendor", &"hardware_vendor", &"furniture_vendor",
	&"clothing_vendor", &"pizza_vendor", &"casino_bartender", &"skate_vendor", &"car_vendor",
	&"store_bodega", &"store_hardware", &"store_clothing", &"store_furniture", &"store_pizzeria",
	CAR_MODS, BUILD_SHOP, SODA_MACHINE, COFFEE_MACHINE, TAXI,
]


static func takes_card(seller: StringName) -> bool:
	return CARD.has(seller)


## The seller id of shelf shop [param business]: [code]store_<kind>[/code]
## ([method StoreCatalog.kind_of]), else its vendor's archetype (the casino bar).
static func for_store(business: StringName) -> StringName:
	var kind := StoreCatalog.kind_of(business)
	if kind != &"":
		return StringName("store_%s" % kind)
	var vendor: Npc = Stores.shop_vendor(business) if Stores != null else null
	return vendor.archetype if vendor != null else &""
