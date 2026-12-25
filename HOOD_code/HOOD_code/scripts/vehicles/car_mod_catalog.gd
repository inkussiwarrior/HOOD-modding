class_name CarModCatalog
extends RefCounted

## Car Pimp data: which custom parts each car model carries, its paint jobs,
## and the underglow colours and performance tiers every car can buy. The
## garage UI ([CarCustomizeWindow]), the look ([CarMods]) and the host's
## price check all read this file; nothing about a model is hardcoded in them.
##
## A car's customization is a flat "selection": slot id -> option id, where a
## missing slot (or "") is that slot's DEFAULT (stock part, factory paint, no
## underglow, stock engine). It travels as [method encode]d JSON on
## [member Vehicle.net_mods] and saves as a dictionary under "mods".
##
## [b]Adding parts to another car[/b]: model the alternatives in its .blend as
## separate objects with unique names, parented and with origins set (a part
## on a moving panel parents to it, like the sedan's spoilers on Trunk), then
## add a row to [constant MODELS] keyed by the model scene path (the car
## scene's Model instance). Each "parts" row is one category:
##   id      slot id (saved; never rename one that shipped)
##   label   UI caption
##   glyph   [method HubTile.paint_glyph] icon
##   focus   camera preset in [constant FOCUS]
##   wheels  true: the options replace the stock wheels; each option lists one
##           node per corner, the name ending in _FL / _FR / _BL / _BR
##   options [{id, label, price, nodes: [object names shown by this option]}]
## "paints" lists the paint jobs: {id, label, price, texture, swatch}; the
## texture must sit in the model's folder (it replaces the body texture the
## same way the random traffic paint does). DEFAULT (free) is added to every
## slot by this file: no part, the car's factory paint, no glow, stock tune.
## "focus" (optional) overrides [constant FOCUS] presets for this model, key
## by key ({preset: {at, yaw, pitch, dist}}), where its parts sit elsewhere
## (the hatch and van spoilers sit on the roof, not a trunk lid).

## Option id of every slot's DEFAULT.
const DEFAULT := ""
## UI caption of the DEFAULT option.
const DEFAULT_LABEL := "DEFAULT"

const SEDAN := "res://assets/Vehicles/Sedan/Sedan.blend"
const SEDAN2 := "res://assets/Vehicles/Sedan2/Sedan2.blend"
const BASIC_CAR := "res://assets/Vehicles/BasicCar/BasicCar.blend"
const BASE_VAN := "res://assets/Vehicles/BaseVan/BaseVan.blend"

const MODELS := {
	SEDAN: {
		"parts": [
			{"id": "spoiler", "label": "SPOILER", "glyph": &"spoiler", "focus": "spoiler", "options": [
				{"id": "lip", "label": "LIP", "price": 450, "nodes": ["Spoiler_Lip"]},
				{"id": "ducktail", "label": "DUCKTAIL", "price": 700, "nodes": ["Spoiler_Ducktail"]},
				{"id": "whaletail", "label": "WHALETAIL", "price": 1100, "nodes": ["Spoiler_Whaletail"]},
				{"id": "gt_wing", "label": "GT WING", "price": 1600, "nodes": ["Spoiler_GTWing"]},
				{"id": "tall_wing", "label": "TALL WING", "price": 2200, "nodes": ["Spoiler_TallWing"]},
			]},
			{"id": "roof", "label": "ROOF", "glyph": &"roof", "focus": "roof", "options": [
				{"id": "roof_wing", "label": "ROOF WING", "price": 650, "nodes": ["Spoiler_Roof"]},
				{"id": "louvers", "label": "LOUVERS", "price": 800, "nodes": ["Spoiler_Louvers"]},
			]},
			{"id": "front_lip", "label": "FRONT LIP", "glyph": &"front_lip", "focus": "front_lip", "options": [
				{"id": "chin", "label": "CHIN", "price": 400, "nodes": ["FrontLip_Chin"]},
				{"id": "splitter", "label": "SPLITTER", "price": 650, "nodes": ["FrontLip_Splitter"]},
				{"id": "three_piece", "label": "THREE-PIECE", "price": 800, "nodes": ["FrontLip_ThreePiece"]},
				{"id": "canards", "label": "CANARDS", "price": 1000, "nodes": ["FrontLip_Canards"]},
			]},
			{"id": "rear_lip", "label": "REAR LIP", "glyph": &"rear_lip", "focus": "rear_lip", "options": [
				{"id": "valance", "label": "VALANCE", "price": 400, "nodes": ["RearLip_Valance"]},
				{"id": "spats", "label": "SPATS", "price": 600, "nodes": ["RearLip_Spats"]},
				{"id": "diffuser", "label": "DIFFUSER", "price": 750, "nodes": ["RearLip_Diffuser"]},
				{"id": "twin_exhaust", "label": "TWIN EXHAUST", "price": 900, "nodes": ["RearLip_TwinExhaust"]},
				{"id": "quad_exhaust", "label": "QUAD EXHAUST", "price": 1300, "nodes": ["RearLip_QuadExhaust"]},
			]},
			{"id": "skirts", "label": "SIDE SKIRTS", "glyph": &"side_skirt", "focus": "skirts", "options": [
				{"id": "flat", "label": "FLAT", "price": 450, "nodes": ["SideSkirt_Flat"]},
				{"id": "running_board", "label": "RUNNING BOARD", "price": 550, "nodes": ["SideSkirt_RunningBoard"]},
				{"id": "wide", "label": "WIDE", "price": 650, "nodes": ["SideSkirt_Wide"]},
				{"id": "splitter", "label": "SPLITTER", "price": 750, "nodes": ["SideSkirt_Splitter"]},
				{"id": "vented", "label": "VENTED", "price": 850, "nodes": ["SideSkirt_Vented"]},
			]},
			{"id": "wheels", "label": "WHEELS", "glyph": &"wheel", "focus": "wheels", "wheels": true, "options": [
				{"id": "steelie", "label": "STEELIES", "price": 500,
					"nodes": ["Wheel_Steelie_FL", "Wheel_Steelie_FR", "Wheel_Steelie_BL", "Wheel_Steelie_BR"]},
				{"id": "whitewall", "label": "WHITEWALLS", "price": 900,
					"nodes": ["Wheel_Whitewall_FL", "Wheel_Whitewall_FR", "Wheel_Whitewall_BL", "Wheel_Whitewall_BR"]},
				{"id": "five_spoke", "label": "FIVE-SPOKE", "price": 1200,
					"nodes": ["Wheel_FiveSpoke_FL", "Wheel_FiveSpoke_FR", "Wheel_FiveSpoke_BL", "Wheel_FiveSpoke_BR"]},
				{"id": "sport", "label": "SPORT", "price": 1500,
					"nodes": ["Wheel_Sport_FL", "Wheel_Sport_FR", "Wheel_Sport_BL", "Wheel_Sport_BR"]},
				{"id": "deep_dish", "label": "DEEP DISH", "price": 1900,
					"nodes": ["Wheel_DeepDish_FL", "Wheel_DeepDish_FR", "Wheel_DeepDish_BL", "Wheel_DeepDish_BR"]},
			]},
		],
		"paints": [
			{"id": "red", "label": "CHERRY RED", "price": 600, "swatch": Color("8e3524"),
				"texture": "res://assets/Vehicles/Sedan/Sedan_car5.png"},
			{"id": "green", "label": "BOTTLE GREEN", "price": 600, "swatch": Color("2f5c55"),
				"texture": "res://assets/Vehicles/Sedan/Sedan_car5_Green.png"},
			{"id": "grey", "label": "GUNMETAL", "price": 600, "swatch": Color("4a4a4a"),
				"texture": "res://assets/Vehicles/Sedan/Sedan_car5_Grey.png"},
			{"id": "taxi", "label": "TAXI", "price": 900, "swatch": Color("d8c52a"),
				"texture": "res://assets/Vehicles/Sedan/Sedan_car5_taxi.png"},
		],
	},
	# Smaller sedan: the sedan's part set and prices.
	SEDAN2: {
		"parts": [
			{"id": "spoiler", "label": "SPOILER", "glyph": &"spoiler", "focus": "spoiler", "options": [
				{"id": "lip", "label": "LIP", "price": 450, "nodes": ["Spoiler_Lip"]},
				{"id": "ducktail", "label": "DUCKTAIL", "price": 700, "nodes": ["Spoiler_Ducktail"]},
				{"id": "whaletail", "label": "WHALETAIL", "price": 1100, "nodes": ["Spoiler_Whaletail"]},
				{"id": "gt_wing", "label": "GT WING", "price": 1600, "nodes": ["Spoiler_GTWing"]},
				{"id": "tall_wing", "label": "TALL WING", "price": 2200, "nodes": ["Spoiler_TallWing"]},
			]},
			{"id": "roof", "label": "ROOF", "glyph": &"roof", "focus": "roof", "options": [
				{"id": "roof_wing", "label": "ROOF WING", "price": 650, "nodes": ["Spoiler_Roof"]},
				{"id": "louvers", "label": "LOUVERS", "price": 800, "nodes": ["Spoiler_Louvers"]},
			]},
			{"id": "front_lip", "label": "FRONT LIP", "glyph": &"front_lip", "focus": "front_lip", "options": [
				{"id": "chin", "label": "CHIN", "price": 400, "nodes": ["FrontLip_Chin"]},
				{"id": "splitter", "label": "SPLITTER", "price": 650, "nodes": ["FrontLip_Splitter"]},
				{"id": "three_piece", "label": "THREE-PIECE", "price": 800, "nodes": ["FrontLip_ThreePiece"]},
				{"id": "canards", "label": "CANARDS", "price": 1000, "nodes": ["FrontLip_Canards"]},
			]},
			{"id": "rear_lip", "label": "REAR LIP", "glyph": &"rear_lip", "focus": "rear_lip", "options": [
				{"id": "valance", "label": "VALANCE", "price": 400, "nodes": ["RearLip_Valance"]},
				{"id": "spats", "label": "SPATS", "price": 600, "nodes": ["RearLip_Spats"]},
				{"id": "diffuser", "label": "DIFFUSER", "price": 750, "nodes": ["RearLip_Diffuser"]},
				{"id": "twin_exhaust", "label": "TWIN EXHAUST", "price": 900, "nodes": ["RearLip_TwinExhaust"]},
				{"id": "quad_exhaust", "label": "QUAD EXHAUST", "price": 1300, "nodes": ["RearLip_QuadExhaust"]},
			]},
			{"id": "skirts", "label": "SIDE SKIRTS", "glyph": &"side_skirt", "focus": "skirts", "options": [
				{"id": "flat", "label": "FLAT", "price": 450, "nodes": ["SideSkirt_Flat"]},
				{"id": "running_board", "label": "RUNNING BOARD", "price": 550, "nodes": ["SideSkirt_RunningBoard"]},
				{"id": "wide", "label": "WIDE", "price": 650, "nodes": ["SideSkirt_Wide"]},
				{"id": "splitter", "label": "SPLITTER", "price": 750, "nodes": ["SideSkirt_Splitter"]},
				{"id": "vented", "label": "VENTED", "price": 850, "nodes": ["SideSkirt_Vented"]},
			]},
			{"id": "wheels", "label": "WHEELS", "glyph": &"wheel", "focus": "wheels", "wheels": true, "options": [
				{"id": "steelie", "label": "STEELIES", "price": 500,
					"nodes": ["Wheel_Steelie_FL", "Wheel_Steelie_FR", "Wheel_Steelie_BL", "Wheel_Steelie_BR"]},
				{"id": "whitewall", "label": "WHITEWALLS", "price": 900,
					"nodes": ["Wheel_Whitewall_FL", "Wheel_Whitewall_FR", "Wheel_Whitewall_BL", "Wheel_Whitewall_BR"]},
				{"id": "five_spoke", "label": "FIVE-SPOKE", "price": 1200,
					"nodes": ["Wheel_FiveSpoke_FL", "Wheel_FiveSpoke_FR", "Wheel_FiveSpoke_BL", "Wheel_FiveSpoke_BR"]},
				{"id": "sport", "label": "SPORT", "price": 1500,
					"nodes": ["Wheel_Sport_FL", "Wheel_Sport_FR", "Wheel_Sport_BL", "Wheel_Sport_BR"]},
				{"id": "deep_dish", "label": "DEEP DISH", "price": 1900,
					"nodes": ["Wheel_DeepDish_FL", "Wheel_DeepDish_FR", "Wheel_DeepDish_BL", "Wheel_DeepDish_BR"]},
			]},
		],
		"paints": [
			{"id": "black", "label": "JET BLACK", "price": 600, "swatch": Color("333333"),
				"texture": "res://assets/Vehicles/Sedan2/Sedan2_black.png"},
			{"id": "blue", "label": "MIDNIGHT BLUE", "price": 600, "swatch": Color("3a3a62"),
				"texture": "res://assets/Vehicles/Sedan2/Sedan2_car2.png"},
			{"id": "red", "label": "OXBLOOD", "price": 600, "swatch": Color("72392b"),
				"texture": "res://assets/Vehicles/Sedan2/Sedan2_red.png"},
		],
	},
	# Hatch: every wing sits on the roof edge, so one SPOILER slot.
	BASIC_CAR: {
		"parts": [
			{"id": "spoiler", "label": "SPOILER", "glyph": &"spoiler", "focus": "spoiler", "options": [
				{"id": "roof_lip", "label": "ROOF LIP", "price": 450, "nodes": ["Spoiler_RoofLip"]},
				{"id": "roof_wing", "label": "ROOF WING", "price": 650, "nodes": ["Spoiler_RoofWing"]},
				{"id": "louvers", "label": "LOUVERS", "price": 800, "nodes": ["Spoiler_Louvers"]},
				{"id": "raised_wing", "label": "RAISED WING", "price": 1100, "nodes": ["Spoiler_RaisedWing"]},
				{"id": "gt_wing", "label": "GT WING", "price": 1600, "nodes": ["Spoiler_GTWing"]},
			]},
			{"id": "front_lip", "label": "FRONT LIP", "glyph": &"front_lip", "focus": "front_lip", "options": [
				{"id": "chin", "label": "CHIN", "price": 400, "nodes": ["FrontLip_Chin"]},
				{"id": "splitter", "label": "SPLITTER", "price": 650, "nodes": ["FrontLip_Splitter"]},
				{"id": "three_piece", "label": "THREE-PIECE", "price": 800, "nodes": ["FrontLip_ThreePiece"]},
				{"id": "canards", "label": "CANARDS", "price": 1000, "nodes": ["FrontLip_Canards"]},
			]},
			{"id": "rear_lip", "label": "REAR LIP", "glyph": &"rear_lip", "focus": "rear_lip", "options": [
				{"id": "valance", "label": "VALANCE", "price": 400, "nodes": ["RearLip_Valance"]},
				{"id": "spats", "label": "SPATS", "price": 600, "nodes": ["RearLip_Spats"]},
				{"id": "diffuser", "label": "DIFFUSER", "price": 750, "nodes": ["RearLip_Diffuser"]},
				{"id": "twin_exhaust", "label": "TWIN EXHAUST", "price": 900, "nodes": ["RearLip_TwinExhaust"]},
				{"id": "quad_exhaust", "label": "QUAD EXHAUST", "price": 1300, "nodes": ["RearLip_QuadExhaust"]},
			]},
			{"id": "skirts", "label": "SIDE SKIRTS", "glyph": &"side_skirt", "focus": "skirts", "options": [
				{"id": "flat", "label": "FLAT", "price": 450, "nodes": ["SideSkirt_Flat"]},
				{"id": "running_board", "label": "RUNNING BOARD", "price": 550, "nodes": ["SideSkirt_RunningBoard"]},
				{"id": "wide", "label": "WIDE", "price": 650, "nodes": ["SideSkirt_Wide"]},
				{"id": "splitter", "label": "SPLITTER", "price": 750, "nodes": ["SideSkirt_Splitter"]},
				{"id": "vented", "label": "VENTED", "price": 850, "nodes": ["SideSkirt_Vented"]},
			]},
			{"id": "wheels", "label": "WHEELS", "glyph": &"wheel", "focus": "wheels", "wheels": true, "options": [
				{"id": "steelie", "label": "STEELIES", "price": 500,
					"nodes": ["Wheel_Steelie_FL", "Wheel_Steelie_FR", "Wheel_Steelie_BL", "Wheel_Steelie_BR"]},
				{"id": "whitewall", "label": "WHITEWALLS", "price": 900,
					"nodes": ["Wheel_Whitewall_FL", "Wheel_Whitewall_FR", "Wheel_Whitewall_BL", "Wheel_Whitewall_BR"]},
				{"id": "five_spoke", "label": "FIVE-SPOKE", "price": 1200,
					"nodes": ["Wheel_FiveSpoke_FL", "Wheel_FiveSpoke_FR", "Wheel_FiveSpoke_BL", "Wheel_FiveSpoke_BR"]},
				{"id": "sport", "label": "SPORT", "price": 1500,
					"nodes": ["Wheel_Sport_FL", "Wheel_Sport_FR", "Wheel_Sport_BL", "Wheel_Sport_BR"]},
				{"id": "deep_dish", "label": "DEEP DISH", "price": 1900,
					"nodes": ["Wheel_DeepDish_FL", "Wheel_DeepDish_FR", "Wheel_DeepDish_BL", "Wheel_DeepDish_BR"]},
			]},
		],
		"paints": [
			{"id": "blue", "label": "COBALT", "price": 600, "swatch": Color("30528a"),
				"texture": "res://assets/Vehicles/BasicCar/BasicCar_car_blue.png"},
			{"id": "green", "label": "OLIVE", "price": 600, "swatch": Color("4c683e"),
				"texture": "res://assets/Vehicles/BasicCar/BasicCar_car_green.png"},
			{"id": "grey", "label": "SILVER", "price": 600, "swatch": Color("909090"),
				"texture": "res://assets/Vehicles/BasicCar/BasicCar_car_grey.png"},
			{"id": "red", "label": "CHERRY RED", "price": 600, "swatch": Color("8a2712"),
				"texture": "res://assets/Vehicles/BasicCar/BasicCar_car_red.png"},
		],
		"focus": {
			"spoiler": {"at": Vector3(0.0, 0.92, -0.72), "yaw": 150.0, "pitch": 24.0, "dist": 0.62},
			"wheels": {"at": Vector3(0.95, 0.24, 0.7), "yaw": 68.0, "pitch": 8.0, "dist": 0.55},
		},
	},
	# Van: bigger panels, about a fifth dearer. Wings sit on the roof.
	BASE_VAN: {
		"parts": [
			{"id": "spoiler", "label": "SPOILER", "glyph": &"spoiler", "focus": "spoiler", "options": [
				{"id": "roof_lip", "label": "ROOF LIP", "price": 550, "nodes": ["Spoiler_RoofLip"]},
				{"id": "roof_duck", "label": "ROOF DUCKTAIL", "price": 800, "nodes": ["Spoiler_RoofDuck"]},
				{"id": "roof_wing", "label": "ROOF WING", "price": 1000, "nodes": ["Spoiler_RoofWing"]},
				{"id": "raised_wing", "label": "RAISED WING", "price": 1300, "nodes": ["Spoiler_RaisedWing"]},
				{"id": "gt_wing", "label": "GT WING", "price": 1900, "nodes": ["Spoiler_GTWing"]},
			]},
			{"id": "front_lip", "label": "FRONT LIP", "glyph": &"front_lip", "focus": "front_lip", "options": [
				{"id": "chin", "label": "CHIN", "price": 500, "nodes": ["FrontLip_Chin"]},
				{"id": "splitter", "label": "SPLITTER", "price": 800, "nodes": ["FrontLip_Splitter"]},
				{"id": "three_piece", "label": "THREE-PIECE", "price": 950, "nodes": ["FrontLip_ThreePiece"]},
				{"id": "canards", "label": "CANARDS", "price": 1200, "nodes": ["FrontLip_Canards"]},
			]},
			{"id": "rear_lip", "label": "REAR LIP", "glyph": &"rear_lip", "focus": "rear_lip", "options": [
				{"id": "valance", "label": "VALANCE", "price": 500, "nodes": ["RearLip_Valance"]},
				{"id": "spats", "label": "SPATS", "price": 700, "nodes": ["RearLip_Spats"]},
				{"id": "diffuser", "label": "DIFFUSER", "price": 900, "nodes": ["RearLip_Diffuser"]},
				{"id": "twin_exhaust", "label": "TWIN EXHAUST", "price": 1100, "nodes": ["RearLip_TwinExhaust"]},
				{"id": "quad_exhaust", "label": "QUAD EXHAUST", "price": 1550, "nodes": ["RearLip_QuadExhaust"]},
			]},
			{"id": "skirts", "label": "SIDE SKIRTS", "glyph": &"side_skirt", "focus": "skirts", "options": [
				{"id": "flat", "label": "FLAT", "price": 550, "nodes": ["SideSkirt_Flat"]},
				{"id": "running_board", "label": "RUNNING BOARD", "price": 650, "nodes": ["SideSkirt_RunningBoard"]},
				{"id": "wide", "label": "WIDE", "price": 800, "nodes": ["SideSkirt_Wide"]},
				{"id": "splitter", "label": "SPLITTER", "price": 900, "nodes": ["SideSkirt_Splitter"]},
				{"id": "vented", "label": "VENTED", "price": 1000, "nodes": ["SideSkirt_Vented"]},
			]},
			{"id": "wheels", "label": "WHEELS", "glyph": &"wheel", "focus": "wheels", "wheels": true, "options": [
				{"id": "steelie", "label": "STEELIES", "price": 600,
					"nodes": ["Wheel_Steelie_FL", "Wheel_Steelie_FR", "Wheel_Steelie_BL", "Wheel_Steelie_BR"]},
				{"id": "whitewall", "label": "WHITEWALLS", "price": 1100,
					"nodes": ["Wheel_Whitewall_FL", "Wheel_Whitewall_FR", "Wheel_Whitewall_BL", "Wheel_Whitewall_BR"]},
				{"id": "five_spoke", "label": "FIVE-SPOKE", "price": 1450,
					"nodes": ["Wheel_FiveSpoke_FL", "Wheel_FiveSpoke_FR", "Wheel_FiveSpoke_BL", "Wheel_FiveSpoke_BR"]},
				{"id": "sport", "label": "SPORT", "price": 1800,
					"nodes": ["Wheel_Sport_FL", "Wheel_Sport_FR", "Wheel_Sport_BL", "Wheel_Sport_BR"]},
				{"id": "deep_dish", "label": "DEEP DISH", "price": 2300,
					"nodes": ["Wheel_DeepDish_FL", "Wheel_DeepDish_FR", "Wheel_DeepDish_BL", "Wheel_DeepDish_BR"]},
			]},
		],
		"paints": [
			{"id": "blue", "label": "FLEET BLUE", "price": 700, "swatch": Color("345a92"),
				"texture": "res://assets/Vehicles/BaseVan/BaseVan_car4.png"},
			{"id": "grey", "label": "GRAPHITE", "price": 700, "swatch": Color("555555"),
				"texture": "res://assets/Vehicles/BaseVan/BaseVan_car4_Grey.png"},
			{"id": "tan", "label": "DESERT TAN", "price": 700, "swatch": Color("d0a060"),
				"texture": "res://assets/Vehicles/BaseVan/BaseVan_car4_Orange.png"},
			{"id": "white", "label": "WORK WHITE", "price": 700, "swatch": Color("c8c8c8"),
				"texture": "res://assets/Vehicles/BaseVan/BaseVan_car4_White.png"},
		],
		"focus": {
			"spoiler": {"at": Vector3(0.0, 0.98, -0.8), "yaw": 150.0, "pitch": 28.0, "dist": 0.66},
			"wheels": {"at": Vector3(0.95, 0.2, 0.71), "yaw": 68.0, "pitch": 8.0, "dist": 0.55},
		},
	},
}

## Underglow colours (any car). One light under the chassis plus two
## unshaded strips under the sills, lit while someone is aboard.
const GLOWS := [
	{"id": "pink", "label": "HOT PINK", "price": 1500, "color": Color(1.0, 0.18, 0.62)},
	{"id": "cyan", "label": "ICE CYAN", "price": 1500, "color": Color(0.1, 0.9, 1.0)},
	{"id": "purple", "label": "PURPLE HAZE", "price": 1500, "color": Color(0.62, 0.2, 1.0)},
	{"id": "lime", "label": "TOXIC LIME", "price": 1500, "color": Color(0.5, 1.0, 0.12)},
	{"id": "red", "label": "BRAKE RED", "price": 1500, "color": Color(1.0, 0.1, 0.08)},
	{"id": "white", "label": "XENON", "price": 1500, "color": Color(0.88, 0.94, 1.0)},
]

## Performance stats (any car): each is its own slot, DEFAULT = stock (x1).
## `stat` is the [Vehicle] multiplier it drives.
const PERF := [
	{"id": "accel", "label": "ACCELERATION", "stat": "accel", "tiers": [
		{"id": "street", "label": "STREET", "price": 1500, "mult": 1.15},
		{"id": "sport", "label": "SPORT", "price": 3500, "mult": 1.3},
		{"id": "race", "label": "RACE", "price": 7500, "mult": 1.45},
	]},
	{"id": "speed", "label": "TOP SPEED", "stat": "speed", "tiers": [
		{"id": "street", "label": "STREET", "price": 2000, "mult": 1.08},
		{"id": "sport", "label": "SPORT", "price": 4500, "mult": 1.16},
		{"id": "race", "label": "RACE", "price": 9000, "mult": 1.25},
	]},
	{"id": "steer", "label": "STEERING", "stat": "steer", "tiers": [
		{"id": "street", "label": "STREET", "price": 1000, "mult": 1.04},
		{"id": "sport", "label": "SPORT", "price": 2500, "mult": 1.08},
		{"id": "race", "label": "RACE", "price": 5000, "mult": 1.12},
	]},
]

## Camera presets for the customize view ([CarCustomizeWindow]). `at` is the
## look point in the car's own bounds: x across (-1 left .. 1 right), y up
## (0 floor .. 1 roof), z along (-1 rear .. 1 nose). `yaw` is where the camera
## stands round the car in degrees (0 in front of the nose, 90 on the right,
## 180 behind), `pitch` its height angle, `dist` its distance in car lengths.
const FOCUS := {
	"overview": {"at": Vector3(0.0, 0.42, 0.0), "yaw": 38.0, "pitch": 14.0, "dist": 1.05},
	"spoiler": {"at": Vector3(0.0, 0.8, -0.86), "yaw": 150.0, "pitch": 18.0, "dist": 0.56},
	"roof": {"at": Vector3(0.0, 0.92, -0.3), "yaw": 140.0, "pitch": 32.0, "dist": 0.72},
	"front_lip": {"at": Vector3(0.0, 0.2, 0.92), "yaw": 24.0, "pitch": 7.0, "dist": 0.6},
	"rear_lip": {"at": Vector3(0.0, 0.2, -0.92), "yaw": 158.0, "pitch": 7.0, "dist": 0.6},
	"skirts": {"at": Vector3(0.0, 0.2, 0.0), "yaw": 90.0, "pitch": 6.0, "dist": 0.82},
	"wheels": {"at": Vector3(0.95, 0.24, 0.58), "yaw": 68.0, "pitch": 8.0, "dist": 0.55},
	"paint": {"at": Vector3(0.0, 0.42, 0.0), "yaw": 142.0, "pitch": 16.0, "dist": 1.0},
	"underglow": {"at": Vector3(0.0, 0.12, 0.0), "yaw": 58.0, "pitch": 9.0, "dist": 0.95},
	"performance": {"at": Vector3(0.0, 0.4, 0.45), "yaw": 22.0, "pitch": 13.0, "dist": 0.95},
}

## Model path -> its built category list ([method categories]).
static var _cache: Dictionary = {}


## The model scene path a car's parts and paints are keyed by.
static func model_key(car: Node) -> String:
	if car == null:
		return ""
	var model := car.get_node_or_null(^"Model")
	if model != null and not model.scene_file_path.is_empty():
		return model.scene_file_path
	var packed: Variant = car.get(&"model_scene")
	if packed is PackedScene:
		return (packed as PackedScene).resource_path
	return ""


## The model's row in [constant MODELS] ({} for a car with no custom parts).
static func model_row(key: String) -> Dictionary:
	return MODELS.get(key, {})


## Camera preset [param preset] for [param car]: [constant FOCUS] with the
## model's own "focus" override on top (overview when unknown).
static func focus(car: Node, preset: String) -> Dictionary:
	var own: Dictionary = model_row(model_key(car)).get("focus", {})
	if own.has(preset):
		return own[preset]
	return FOCUS.get(preset, FOCUS["overview"])


## The customize menu for [param car], in UI order: the model's part
## categories, PAINT (when it has paint jobs), UNDERGLOW, PERFORMANCE. Each is
## {id, label, glyph, focus, slots}; a slot is {id, label, options} with the
## DEFAULT option first; part slots also carry `wheels`.
static func categories(car: Node) -> Array:
	return categories_for(model_key(car))


static func categories_for(key: String) -> Array:
	if _cache.has(key):
		return _cache[key]
	var out: Array = []
	var row := model_row(key)
	for part: Dictionary in row.get("parts", []):
		var options: Array = [_default()]
		for option: Dictionary in part["options"]:
			options.append(option)
		var slot := {"id": String(part["id"]), "label": String(part["label"]), "options": options,
			"wheels": bool(part.get("wheels", false))}
		out.append({"id": String(part["id"]), "label": String(part["label"]), "glyph": part["glyph"],
			"focus": String(part.get("focus", "overview")), "slots": [slot]})
	var paints: Array = row.get("paints", [])
	if not paints.is_empty():
		var options: Array = [_default()]
		options.append_array(paints)
		out.append({"id": "paint", "label": "PAINT", "glyph": &"paint", "focus": "paint",
			"slots": [{"id": "paint", "label": "PAINT", "options": options}]})
	var glow: Array = [_default()]
	glow.append_array(GLOWS)
	out.append({"id": "glow", "label": "UNDERGLOW", "glyph": &"underglow", "focus": "underglow",
		"slots": [{"id": "glow", "label": "UNDERGLOW", "options": glow}]})
	var perf_slots: Array = []
	for stat: Dictionary in PERF:
		var tiers: Array = [_default()]
		tiers.append_array(stat["tiers"])
		perf_slots.append({"id": String(stat["id"]), "label": String(stat["label"]), "options": tiers,
			"stat": String(stat["stat"])})
	out.append({"id": "performance", "label": "PERFORMANCE", "glyph": &"engine", "focus": "performance",
		"slots": perf_slots})
	_cache[key] = out
	return out


static func _default() -> Dictionary:
	return {"id": DEFAULT, "label": DEFAULT_LABEL, "price": 0}


## Slot id -> slot row, for [param car]'s model.
static func slots(car: Node) -> Dictionary:
	var out: Dictionary = {}
	for category: Dictionary in categories(car):
		for slot: Dictionary in category["slots"]:
			out[slot["id"]] = slot
	return out


## The option row [param option_id] of [param slot] ({} when unknown).
static func option_in(slot: Dictionary, option_id: String) -> Dictionary:
	for option: Dictionary in slot.get("options", []):
		if String(option["id"]) == option_id:
			return option
	return {}


## Option id chosen for [param slot_id] in [param selection] (DEFAULT if none).
static func chosen(selection: Dictionary, slot_id: String) -> String:
	return String(selection.get(slot_id, DEFAULT))


## [param selection] with unknown slots and options dropped, and DEFAULT
## picks removed (a missing slot means DEFAULT).
static func clean(car: Node, selection: Dictionary) -> Dictionary:
	var known := slots(car)
	var out: Dictionary = {}
	for key: Variant in selection:
		var slot_id := String(key)
		var option_id := String(selection[key])
		if option_id == DEFAULT or not known.has(slot_id):
			continue
		if option_in(known[slot_id], option_id).is_empty():
			continue
		out[slot_id] = option_id
	return out


## Basket lines going from [param owned] to [param wanted], in menu order:
## {slot, slot_label, option, label, price}. A DEFAULT line costs nothing.
static func changes(car: Node, owned: Dictionary, wanted: Dictionary) -> Array:
	var out: Array = []
	for category: Dictionary in categories(car):
		for slot: Dictionary in category["slots"]:
			var slot_id := String(slot["id"])
			var have := chosen(owned, slot_id)
			var want := chosen(wanted, slot_id)
			if have == want:
				continue
			var option := option_in(slot, want)
			if option.is_empty():
				continue
			out.append({"slot": slot_id, "slot_label": String(slot["label"]), "option": want,
				"label": String(option["label"]), "price": int(option.get("price", 0))})
	return out


## What going from [param owned] to [param wanted] costs.
static func cost(car: Node, owned: Dictionary, wanted: Dictionary) -> int:
	var total := 0
	for line: Dictionary in changes(car, owned, wanted):
		total += int(line["price"])
	return total


## Speed / acceleration / steering multiplier [param selection] gives
## ([param stat] = "accel", "speed" or "steer").
static func multiplier(selection: Dictionary, stat: String) -> float:
	for row: Dictionary in PERF:
		if String(row["stat"]) != stat:
			continue
		var want := chosen(selection, String(row["id"]))
		for tier: Dictionary in row["tiers"]:
			if String(tier["id"]) == want:
				return float(tier["mult"])
	return 1.0


## Glow colour of [param selection] (alpha 0 = no underglow).
static func glow_color(selection: Dictionary) -> Color:
	var want := chosen(selection, "glow")
	for row: Dictionary in GLOWS:
		if String(row["id"]) == want:
			return row["color"]
	return Color(0, 0, 0, 0)


## The paint texture [param selection] puts on a car of model [param key]
## ("" = the car's factory paint).
static func paint_texture(key: String, selection: Dictionary) -> String:
	var want := chosen(selection, "paint")
	if want == DEFAULT:
		return ""
	for row: Dictionary in model_row(key).get("paints", []):
		if String(row["id"]) == want:
			return String(row["texture"])
	return ""


## Every node name the model's options show (the parts hidden by default).
static func part_nodes(key: String) -> PackedStringArray:
	var out := PackedStringArray()
	for part: Dictionary in model_row(key).get("parts", []):
		for option: Dictionary in part["options"]:
			for node_name: String in option.get("nodes", []):
				out.append(node_name)
	return out


## Stable text form for the wire and comparisons ("" = all DEFAULT).
static func encode(selection: Dictionary) -> String:
	var plain: Dictionary = {}
	for key: Variant in selection:
		var value := String(selection[key])
		if value != DEFAULT:
			plain[String(key)] = value
	if plain.is_empty():
		return ""
	return JSON.stringify(plain, "", true)


static func decode(text: String) -> Dictionary:
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	var out: Dictionary = {}
	for key: Variant in parsed:
		out[String(key)] = String(parsed[key])
	return out
