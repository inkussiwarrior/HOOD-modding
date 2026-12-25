class_name DialogueBank
extends RefCounted

## All NPC text in one place. Each archetype defines its look, its ambient
## one-liners and the options offered when you talk to it.
##
## Tutorial / quest talks live in [QuestDialogue]. Npc merges those options
## on top of the lists here.
##
## Add an archetype here and the spawner can use it immediately - no new
## scenes or scripts required.

const ARCHETYPES := {
	&"neighbour": {
		"display_name": "Neighbour",
		"tint": Color(0.42, 0.46, 0.58),
		"height": 1.75,
		"walk_speed": 1.5,
		"max_health": 60.0,
		"greeting": ["Alright?", "You look rough.", "Still here, then."],
		"ambient": [
			"Pipes were banging all night.",
			"Landlord's not been round in weeks.",
			"I heard someone asking after you.",
			"Don't use the lift. Just don't.",
		],
		"options": [
			{"id": &"chat", "label": "Make small talk"},
			{"id": &"rumour", "label": "Ask about the building"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"resident": {
		"display_name": "Resident",
		"tint": Color(0.46, 0.44, 0.50),
		"height": 1.74,
		"walk_speed": 1.3,
		"max_health": 55.0,
		"greeting": ["Do I know you?", "This is a private floor.", "What do you want?"],
		"ambient": [
			"Where did I put the remote...",
			"Rent's due again. Brilliant.",
			"Someone's cooking fish. Again.",
			"Bloody radiator.",
		],
		"panic": ["Get the fuck out of my flat!", "Help! Somebody!", "Police! I'm calling the police!",
			"Don't hurt me!"],
		"options": [
			{"id": &"chat", "label": "Make small talk"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"scrapper": {
		"display_name": "Scrap Dealer",
		# Shop staff: placed and pinned, the VendorGuard keeps them at their post
		# (killed or fled, they are back there later). `*_vendor` rows need no flag.
		"keeps_post": true,
		# Talk volume hugs his body (Npc._size_talk_volume): the old 0.7 m
		# cylinder covered the floor by his counter and won the E over
		# stacks dropped there.
		"talk_radius": 0.36,
		"talk_height": 1.8,
		"tint": Color(0.52, 0.40, 0.24),
		"height": 1.68,
		"walk_speed": 1.2,
		"max_health": 80.0,
		"greeting": ["Show me what you've got.", "Metal? Wire? Anything.", "Cash on the spot."],
		"ambient": [
			"Copper's up this week.",
			"No questions, no receipts.",
			"Bring me gears, I'll take gears.",
		],
		"options": [
			{"id": &"open_sell", "label": "Sell piece by piece"},
			{"id": &"sell_junk", "label": "Sell all scrap and parts"},
			{"id": &"price_check", "label": "Ask about prices"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"collector": {
		"display_name": "Collector",
		"tint": Color(0.24, 0.22, 0.26),
		"height": 1.88,
		"walk_speed": 1.0,
		"max_health": 100.0,
		"greeting": ["He knows you're working.", "The number goes up either way.",
			"You've met me before. You just don't remember."],
		"ambient": [
			"Tick.",
			"He's patient. I'm not.",
			"Nice place. Shame.",
		],
		"options": [
			{"id": &"pay_bill", "label": "Pay the current bill"},
			{"id": &"who", "label": "Ask who he is"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"wanderer": {
		"display_name": "Citizen",
		"tint": Color(0.36, 0.44, 0.40),
		"height": 1.72,
		"walk_speed": 1.8,
		"max_health": 50.0,
		"greeting": ["...", "Not now.", "Watch it."],
		"ambient": ["...", "Cold out.", "Move."],
		"panic": ["Shit!", "Run!", "Get down!", "I'm out.", "Oh fuck."],
		"options": [
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"mafia": {
		"display_name": "Crew",
		"tint": Color(0.22, 0.20, 0.22),
		"height": 1.80,
		"walk_speed": 1.35,
		"max_health": 70.0,
		"greeting": ["You lost?", "Keep walking.", "We don't know you."],
		"ambient": [
			"Don't stare.",
			"He's late.",
			"This block's ours.",
			"Phone later.",
		],
		"options": [
			{"id": &"chat", "label": "What's the crew up to?"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	## Named gang contacts. Name, model and lines come from [ContactCatalog];
	## this row only sets the shape of the body and the fallback text.
	&"gang_contact": {
		"display_name": "Contact",
		"tint": Color.WHITE,
		"height": 1.80,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 95.0,
		"greeting": ["What.", "Talk.", "Make it quick."],
		"ambient": [
			"Don't linger.",
			"Eyes on the street, not on me.",
		],
		"options": [
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"gas_vendor": {
		"display_name": "Gas Station Vendor",
		"tint": Color(0.46, 0.38, 0.28),
		"height": 1.74,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 70.0,
		"greeting": ["Need a drink? I got snacks.", "Cash on the counter.",
			"Don't drip oil on the floor."],
		"ambient": [
			"Pump outside, pay in here. Don't drive off.",
			"Beans, noodles, something wet. That's civilisation.",
			"If you can eat it, I probably have it.",
		],
		"options": [
			{"id": &"browse_shop", "label": "Browse the counter"},
			{"id": &"fill_tank", "label": "Fill Up Tank"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"grocery_vendor": {
		"display_name": "Grocery Cashier",
		"model": "res://assets/Characters/TomBoyGirl.glb",
		"tint": Color.WHITE,
		"height": 1.68,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 70.0,
		"greeting": ["Welcome to Save-Rite.", "Next in line.", "Find everything okay?"],
		"ambient": [
			"Cleanup on aisle two. Again.",
			"Carts go back in the corral, people.",
			"Freezer's humming. That's a good sign.",
		],
		"options": [
			{"id": &"browse_shop", "label": "Browse the shelves"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"hardware_vendor": {
		"display_name": "Hardware Vendor",
		"model": "res://assets/Characters/JacketGuy.glb",
		"tint": Color.WHITE,
		"height": 1.78,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 75.0,
		"greeting": ["Need a bench? Screws? Wire?", "Cash. No receipts.",
			"If it bolts down, I sell it."],
		"ambient": [
			"Sheet metal's in the back.",
			"Don't ask me to assemble it.",
			"Couches are next door. I do benches.",
		],
		"options": [
			{"id": &"browse_shop", "label": "Browse the hardware"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"furniture_vendor": {
		"display_name": "Furniture Vendor",
		"model": "res://assets/Characters/WhiteGuyWhiteShirt.glb",
		"tint": Color.WHITE,
		"height": 1.76,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 75.0,
		"greeting": ["Couches, desks, a fridge that almost cools.", "Cash. I don't haul it up for you.",
			"If you sit on it, I sell it."],
		"ambient": [
			"Measure twice. I buy it back cheap.",
			"Flat-pack. You assemble.",
			"Hardware next door does benches. I do the living room.",
		],
		"options": [
			{"id": &"browse_shop", "label": "Browse the furniture"},
			{"id": &"sell_furniture", "label": "Sell furniture"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"clothing_vendor": {
		"display_name": "Clothing Vendor",
		"model": "res://assets/Characters/YellowShirtGuy.glb",
		"tint": Color.WHITE,
		"height": 1.76,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 75.0,
		"greeting": ["Hats on the left, coats on the right.", "Cash. No fitting room.",
			"If it goes on your back, I sell it."],
		"ambient": [
			"Same cut in ten colours. Pick one.",
			"Hood up, hood down. Your call.",
			"You look cold. Buy a coat.",
		],
		"options": [
			{"id": &"browse_shop", "label": "Buy clothes"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"skate_vendor": {
		"display_name": "Skate Vendor",
		"model": "res://assets/Characters/CyanShirtGuy.glb",
		"tint": Color.WHITE,
		"height": 1.77,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 70.0,
		"greeting": ["Yo. Decks on the wall, wheels on the counter.", "Card's fine. We're legit.",
			"Mind the dog. He bites decks, not people."],
		"ambient": [
			"Cops kicked us off the bank steps again.",
			"That ledge outside? Waxed it myself.",
			"Fresh grip goes on free. Don't tell anyone.",
		],
		"options": [
			{"id": &"browse_shop", "label": "Look at the boards"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	# The Pawn Shop's broker: his second-hand shelf (Npc.PAWN_STOCK), and
	# "Sell items" opens the pawn sell window (pick a stack, an amount, see
	# the price, then sell). No sell-all on purpose.
	&"pawn_vendor": {
		"display_name": "Pawnbroker",
		"model": "res://assets/Characters/AfricanHappyGuy.glb",
		"tint": Color.WHITE,
		"height": 1.78,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 75.0,
		"greeting": ["Buying or selling?", "Everything's got a price. Even that.",
			"Cash on the counter. No sob stories."],
		"ambient": [
			"That TV works. Mostly.",
			"Gold's up this week. Bring me gold.",
			"No receipts, no refunds, no questions.",
		],
		"options": [
			{"id": &"browse_shop", "label": "See what's for sale"},
			{"id": &"open_sell", "label": "Sell items"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	# The car dealership's salesman (CarDealerNpc): "Look at the cars" opens
	# the catalog window (CarDealerCatalog). Card payments.
	&"car_vendor": {
		"display_name": "Car Salesman",
		"model": "res://assets/Characters/BaseCharacterPSX.glb",
		"look": "random",
		"tint": Color.WHITE,
		"height": 1.8,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 80.0,
		"worn": "2:suit_jacket_navy,3:suit_pants_navy,4:dress_shoes_brown,8:sunglasses",
		"greeting": ["Every car on this floor is clean. Papers and everything.",
			"Cash or card, friend. Both spend the same.",
			"You look like somebody who's tired of taking the bus."],
		"ambient": [
			"Nobody walks in this city. Nobody who matters.",
			"No test drives. Last guy's still out there.",
			"That one had one owner. Mostly.",
		],
		"options": [
			{"id": &"browse_cars", "label": "Look at the cars"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	# Spin Cycle Laundromat's manager (TurfCatalog `laundromat`): sells nothing,
	# just minds the machines.
	&"laundromat_manager": {
		"display_name": "Laundromat Manager",
		"model": "res://assets/Characters/AsianWhiteGirl.glb",
		"tint": Color.WHITE,
		"height": 1.68,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 65.0,
		"greeting": ["Machines take quarters. I don't make change.", "Dryer four eats socks. Don't use it.",
			"Folding table's not a bed."],
		"ambient": [
			"Somebody washed a pen again. Everything's blue.",
			"Lint trap's full. It's always full.",
			"Saturdays the whole block's in here. Bring a book.",
		],
		"options": [
			{"id": &"chat", "label": "Make small talk"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"gun_vendor": {
		"display_name": "Gun Dealer",
		"model": "res://assets/Characters/JackedGuy.glb",
		"tint": Color.WHITE,
		"height": 1.84,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 140.0,
		"greeting": ["Hands off the glass.", "Cash first. Questions never.",
			"If it goes bang, I sell it."],
		"ambient": [
			"Rounds are by the box. Don't ask for singles.",
			"Vests in the back. You'll want one.",
			"Point that at the floor.",
		],
		"options": [
			{"id": &"browse_shop", "label": "Show me the case"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	## The black market (scenes/world/buildings/black_market_building.tscn).
	## Map-placed; the look is all archetype data. Masked guards and buyers
	## stand on BaseCharacterPSX (the mask and vests are authored on it) with
	## a seeded random look (`look: "random"`, [method Npc.apply_random_look]);
	## a `worn` list gives each buyer one outfit. Nobody in here panics at a gun.
	&"blackmarket_vendor": {
		"display_name": "Black Market Dealer",
		"model": "res://assets/Characters/WhiteGuyTwo.glb",
		"tint": Color.WHITE,
		"height": 1.80,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"spots_guns": false,
		"max_health": 140.0,
		"worn": "1:beanie,2:flannel_green,3:jeans_dark,4:boots_black,5:body_vest",
		"greeting": ["Serial numbers cost extra. Joking. There aren't any.",
			"You weren't followed. Right?", "Cash. No names. No receipts."],
		"ambient": [
			"Everything here fell off a truck. A lot of trucks.",
			"Test fire it on your own time.",
			"Tell anybody about this place and you're the next delivery.",
		],
		"options": [
			{"id": &"browse_shop", "label": "What's under the counter?"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"blackmarket_guard": {
		"display_name": "Guard",
		"model": "res://assets/Characters/BaseCharacterPSX.glb",
		"look": "random",
		"tint": Color.WHITE,
		"height": 1.84,
		"walk_speed": 1.2,
		"wander_radius": 0.0,
		"pinned": true,
		"spots_guns": false,
		"max_health": 120.0,
		"armed": true,
		"worn": "9:robber_mask,2:hoodie,3:cargo_pants_camo,4:boots_black,7:tactical_gloves,5:body_vest_medium",
		"greeting": ["Keep walking. Slowly.", "Shop's that way. Don't touch shit.",
			"You pull it in here, you eat it in here."],
		"ambient": [
			"Smells like piss and gun oil. Home.",
			"Eyes front.",
			"I'm not a greeter.",
		],
		"options": [
			{"id": &"chat", "label": "Quiet night?"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	## Lenny, the Hitman Contract broker ([JobGiverNpc] with `serves` hitman):
	## unmasked, so the crew knows who to talk to. His talk is Jobs' brief.
	&"blackmarket_broker": {
		"display_name": "Lenny",
		"keeps_post": true,
		"model": "res://assets/Characters/BaseCharacterPSX.glb",
		"look": "random",
		"tint": Color.WHITE,
		"height": 1.76,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"spots_guns": false,
		"max_health": 90.0,
		"worn": "1:beanie,2:trench_coat,3:suit_pants_black,4:dress_shoes_black,7:leather_gloves",
		"ambient": [
			"Everybody's got a price. Most of them are cheap.",
			"I don't kill people. I make introductions.",
			"Phone's buzzing. Somebody's having a bad day.",
		],
		"options": [
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"blackmarket_patron": {
		"display_name": "Buyer",
		"model": "res://assets/Characters/BaseCharacterPSX.glb",
		"look": "random",
		"tint": Color.WHITE,
		"height": 1.78,
		"walk_speed": 0.9,
		"wander_radius": 2.0,
		"spots_guns": false,
		"max_health": 60.0,
		"worn": [
			"9:robber_mask,2:puffer_vest,3:jeans_black,4:sneakers_black",
			"9:ski_mask_camo,2:trench_coat,3:khakis,4:boots_suede",
			"9:robber_mask,2:hoodie,3:sweatpants_grey,4:sneakers_white",
			"9:robber_mask,2:denim_jacket,3:jeans_dark,4:boots_black",
			"9:ski_mask_camo,2:puffer_jacket,3:cargo_pants_camo,4:sneakers_red",
		],
		"greeting": ["Don't look at me.", "I'm just browsing. For a friend.",
			"You didn't see me, I didn't see you."],
		"ambient": [
			"Ten percent off if you buy two? No? Fuck.",
			"My cousin got a rifle here. Then he got ten years.",
			"Which one's the quiet one?",
		],
		"options": [
			{"id": &"chat", "label": "Buying?"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	## The street stick-up ([RobberNpc], [WorldEventCatalog] `robber`): masked,
	## a pistol out, a seeded random look on BaseCharacterPSX. Never talked to
	## with E; his talk is the stick-up the host opens on the victim's screen.
	## `replies` are the victim's options, the other keys his lines per beat.
	&"robber": {
		"display_name": "Stick-up Kid",
		"model": "res://assets/Characters/BaseCharacterPSX.glb",
		"look": "random",
		"tint": Color.WHITE,
		"height": 1.8,
		"walk_speed": 1.5,
		"wander_radius": 0.0,
		"spots_guns": false,
		"max_health": 80.0,
		"armed": true,
		"worn": [
			"9:robber_mask,2:hoodie,3:sweatpants_grey,4:sneakers_white",
			"9:ski_mask_camo,2:track_jacket_red,3:track_pants_red,4:sneakers_black",
			"9:robber_mask,2:puffer_jacket,3:jeans_black,4:boots_black",
			"9:robber_mask,2:jacket,3:jeans_dark,4:sneakers_black,7:leather_gloves",
			"9:ski_mask_camo,2:puffer_vest,3:cargo_pants_camo,4:boots_suede",
			"9:robber_mask,2:bomber_jacket,3:jeans_light,4:sneakers_red",
		],
		"call_out": ["Ayo! Don't fuckin' move!", "Yo! You! Stay right there!",
			"Hold up, hold up, big man!"],
		"stickup": [
			"Run them pockets, fam. Slowly. Don't make this weird.",
			"Clean out ya pockets for me, bro. All of it. Now.",
			"Don't look at me, look at the strap. Pockets. Empty 'em.",
			"Ayo, this a robbery, ya feel me? Pockets out, quick quick.",
		],
		"sure": ["You sure 'bout that, fam?", "Say that again. Look at the gun. You sure?",
			"Bro. I got a gun. You *sure*?"],
		"back_down": ["Thought so. Pockets.", "Smart man. Now run it.",
			"Yeah, that's what I fuckin' thought. Go on."],
		"short": [
			"That's it? Nah, that's light, bro. Run me more.",
			"You think I'm out here for crumbs? More.",
			"I ain't takin' that home to my mans. Dig deeper.",
		],
		"paid": [
			"Pleasure doin' business. Don't follow me.",
			"Good lookin' out. Turn around and count to fifty.",
			"Aight, we good. You ain't see shit.",
		],
		"broke_leave": [
			"Damn, you really broke. Get a job, bro.",
			"Wow. Waste of my fuckin' time. Move.",
			"Bro's poorer than me. That's sad. I'm out.",
		],
		"call_bs": [
			"Bullshit. I can see ya pockets, bro. Again.",
			"Nah, you lyin'. Try that again and I pop you.",
		],
		"cancel_give": ["Don't play with me. Pockets.", "You stallin'? Don't stall me."],
		"shoot": ["Should've listened.", "Bet.", "Aight, your choice."],
		"fight": ["Oh, you want smoke?!", "Who the fuck is you?!", "Back the fuck up!"],
		"replies": {
			"refuse": "Fuck off. You ain't gettin' shit.",
			"give": "Aight, aight. Take something.",
			"nothing": "Bro, I got nothing on me. I swear.",
			"sure_yes": "Yeah. I'm sure.",
			"sure_no": "Nah nah nah, wait. Hold up.",
			"done": "Leave",
		},
		"greeting": ["Keep walking."],
		"ambient": ["..."],
		"options": [
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"pizza_vendor": {
		"display_name": "Pizza Cook",
		"model": "res://assets/Characters/AsianGuy.glb",
		"tint": Color.WHITE,
		"height": 1.74,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 70.0,
		"greeting": ["Slice or a whole pie?", "Oven's hot. Order up.",
			"Cash on the counter, pizza in your hands."],
		"ambient": [
			"Pepperoni or nothing. That's the menu.",
			"Fresh out the oven. Mostly.",
			"Tables are for paying customers.",
		],
		"options": [
			{"id": &"browse_shop", "label": "See the menu"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"gardener": {
		"display_name": "The Gardener",
		"keeps_post": true,
		# The grow story and Pack It Up run through him: killed, he stands back
		# at his post this many seconds later, seen or not ([VendorGuard]).
		"respawn_seconds": 1.0,
		"model": "res://assets/Characters/AfricanShortsGuy.glb",
		"tint": Color.WHITE,
		"height": 1.76,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 75.0,
		# Sells grow kit to armed crews all day: a drawn gun never makes him jumpy.
		"spots_guns": false,
		"greeting": ["Pots, seeds, jars. Keep it green.", "Cash. No questions about the harvest.",
			"If it grows, I sell the kit."],
		"ambient": [
			"Water them or they sulk. Like my ex.",
			"Lights in the back if you want yield.",
			"Empty jars. You fill them.",
		],
		"options": [
			{"id": &"browse_shop", "label": "Browse the garden"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"weed_client": {
		"display_name": "Client",
		"model": "res://assets/Characters/WhiteGuy.glb",
		"tint": Color.WHITE,
		"height": 1.78,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 70.0,
		"greeting": ["You're late.", "Quick. Quiet.", "Show me the jar."],
		"ambient": [
			"I don't stand around for free.",
			"Keep your voice down.",
		],
		"options": [
			{"id": &"leave", "label": "Leave"},
		],
	},
	# A shop's hired employee ([StoreEmployeeNpc]); the crew names him, the
	# body is picked at hire. His replies live in the script.
	&"store_employee": {
		"display_name": "Employee",
		"tint": Color.WHITE,
		"height": 1.78,
		"walk_speed": 1.9,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 70.0,
		"greeting": ["Boss.", "What's up, boss?", "You need something, boss?"],
		"ambient": [
			"Shelves don't stock themselves. Well, they do. It's me.",
			"Minimum wage, maximum boxes.",
		],
		"options": [
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"job_giver": {
		"display_name": "Contact",
		"tint": Color.WHITE,
		"height": 1.78,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 70.0,
		"greeting": ["You the one who called?", "There you are.", "Took your time."],
		"ambient": [
			"Clock's running.",
			"Don't make me wait.",
		],
		"options": [
			{"id": &"leave", "label": "Leave"},
		],
	},
	# Taxi Driver fares ([TaxiFareNpc]). `hail` when the cab pulls up, `ride`
	# now and then from the back seat, `thanks` getting out.
	&"taxi_fare": {
		"display_name": "Passenger",
		"tint": Color.WHITE,
		"height": 1.74,
		"walk_speed": 1.7,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 60.0,
		"greeting": ["You the cab? Where's the car?", "I'm waiting on a ride.", "Not now, I'm on hold."],
		"ambient": [
			"Twenty minutes. Twenty.",
			"Come on, come on...",
			"Should've walked.",
		],
		"hail": ["Taxi! Over here!", "Yo! Cab!", "Finally. Hey! Taxi!", "That's me! That's me!"],
		"ride": [
			"Don't take the avenue, it's a parking lot.",
			"My cousin drove a cab. Got shot twice. Nice guy.",
			"Rent went up again. Landlord bought a boat.",
			"You see that? Cops don't even slow down anymore.",
			"Smells like fries in here. Not complaining.",
			"If anybody asks, you never saw me.",
		],
		"thanks": ["Keep the change. There's no change.", "Thanks. Drive safe, or don't.",
			"Same time tomorrow? Kidding.", "Good ride. Better than the bus."],
		"options": [
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"gaimania_zakaria": {
		"display_name": "Gaimania Zakaria",
		"model": "res://assets/Characters/GaimaniaZakaria.glb",
		"tint": Color.WHITE,
		"height": 1.85,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 85.0,
		"greeting": [
			"Racks for cash. Printers I build.",
			"You got parts, or are you wasting my time?",
			"Make it quick.",
		],
		"ambient": [
			"I build. That's the bio.",
			"Cash for the racks.",
			"Don't ask where the paper goes. Seriously, don't.",
		],
		"options": [
			{"id": &"browse_shop", "label": "What are you selling?"},
			{"id": &"build_printers", "label": "Can you build for me?"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"homeless": {
		"display_name": "Homeless",
		"tint": Color(0.40, 0.36, 0.30),
		"height": 1.70,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 45.0,
		"greeting": ["Spare anything?", "Cold out here.", "..."],
		"ambient": [
			"Got a smoke?",
			"Don't look at me like that.",
			"This corner's mine, asshole.",
		],
		# Gifts ([HomelessNpc] `give_*` replies): the $5, the $20, and a
		# player whose pocket came up short after all.
		"thanks_small": [
			"Five bucks. Look at the big spender. Thanks, man.",
			"That's a coffee. Or half a bottle. Cheers.",
			"Not much, but it beats the last fifty assholes who walked past.",
			"God bless. Or whoever's still listening.",
		],
		"thanks_big": [
			"Twenty? Holy shit. I'm eating tonight, brother.",
			"You're alright, you know that? Don't let anyone tell you different.",
			"Damn. If anyone asks, I never saw you. Whatever you did.",
			"Twenty bucks! Tonight I drink the good shit.",
		],
		"broke": [
			"Your pockets are emptier than mine, pal.",
			"Don't tease a man like that.",
		],
		"options": [
			{"id": &"chat", "label": "You alright?"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	## Lucky 14, the casino behind door B-14 in the underpass.
	&"casino_dealer": {
		"display_name": "Dealer",  # MSGCTXT: npc name
		# The name is also a plain word ("Dealer" pins the arms dealer), so it
		# translates as a name (Interactable.name_context, the dialogue speaker).
		"name_context": &"npc name",
		"keeps_post": true,
		"model": "res://assets/Characters/WhiteGuyWhiteShirt.glb",
		"tint": Color.WHITE,
		"height": 1.80,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 80.0,
		"greeting": ["Place your bets.", "House rules on the felt.", "Sit down if you're playing."],
		"ambient": [
			"Cards up.",
			"Dealer stands on seventeen.",
			"No touching the chips.",
		],
		"options": [
			{"id": &"chat", "label": "Good table tonight?"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"casino_bartender": {
		"display_name": "Bartender",
		"keeps_post": true,
		"model": "res://assets/Characters/AsianGirl.glb",
		"tint": Color.WHITE,
		"height": 1.70,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 70.0,
		"greeting": ["What are we drinking?", "Bar's open.", "Long night?"],
		"ambient": [
			"Ice is extra. Kidding.",
			"Winners tip.",
			"Losers drink more.",
		],
		"options": [
			{"id": &"browse_shop", "label": "Get a drink"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"casino_bouncer": {
		"display_name": "Door",  # MSGCTXT: npc name
		"name_context": &"npc name",
		"keeps_post": true,
		"model": "res://assets/Characters/JackedGuy.glb",
		"tint": Color.WHITE,
		"height": 1.92,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 140.0,
		"greeting": ["Keep it civil in here.", "No guns out. Ever.", "You're on camera."],
		"ambient": [
			"Hands where the cameras see them.",
			"House always wins.",
		],
		"options": [
			{"id": &"chat", "label": "Busy tonight?"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"casino_cashier": {
		"display_name": "Cashier",
		"keeps_post": true,
		"model": "res://assets/Characters/AsianGuy.glb",
		"tint": Color.WHITE,
		"height": 1.74,
		"walk_speed": 0.0,
		"wander_radius": 0.0,
		"pinned": true,
		"max_health": 70.0,
		"greeting": ["Cash only on the floor.", "Machines take bills.", "Count it before you leave."],
		"ambient": [
			"Big winner on three.",
			"Next.",
		],
		"options": [
			{"id": &"chat", "label": "Anyone hit big tonight?"},
			{"id": &"leave", "label": "Leave"},
		],
	},
	## The borrower ([BorrowerEvent], [WorldEventCatalog] `borrower`): a plain
	## citizen with a random street face who walks up and asks for a loan.
	## `reasons` take the ask and the promised payback (%s, %s); `paid` takes
	## the payback; `replies` are the player's options (lend / half take the
	## amount).
	&"borrower": {
		"display_name": "Citizen",
		"tint": Color(0.36, 0.44, 0.40),
		"height": 1.72,
		"walk_speed": 2.2,
		"max_health": 50.0,
		"greeting": ["Not now, man.", "Later. I'm thinking.", "..."],
		"ambient": ["...", "Tomorrow. Tomorrow I'm good."],
		"panic": ["Shit!", "Run!", "Get down!", "I'm out.", "Oh fuck."],
		"hail": ["Hey! Hey, got a second?", "Yo, excuse me! Boss!", "Hey, friend. Friend! One second."],
		"reasons": [
			"My car got towed, man. I need %s to get it out. You get %s back tomorrow, swear down.",
			"Landlord's changing the locks tonight. Spot me %s? I bring you %s tomorrow, on my kids.",
			"I got a sure thing at the Lucky 14. Lend me %s, I hand you %s tomorrow. Easy money.",
			"My girl's birthday and I'm dry. %s. Tomorrow you get %s, no bullshit.",
			"I owe a guy. A bad guy. %s gets him off me. You see %s tomorrow, I swear.",
			"Somebody lifted my wallet and the bus home ain't free. %s now, %s back tomorrow.",
			"Vet's holding my dog till I pay. %s. I'll bring you %s tomorrow, hand to God.",
		],
		"lent": ["You're a saint. Tomorrow. I swear.", "My man! Tomorrow, I find you.",
			"Legend. You won't regret it."],
		"lent_half": ["Half. Okay. Half works. Tomorrow.", "Better than nothing. I'll find you."],
		"refused": ["Yeah. Figures.", "Cold world, man.", "Alright, alright. Fuck me for asking."],
		"short": ["You don't even have it on you? Come on, man."],
		"paid": [
			"Told you I was good for it. %s, like I said.",
			"Here. %s. Count it. We square?",
			"Bet you thought I ran. %s. Thanks, for real.",
		],
		"replies": {
			"lend": "Fine. Here's %s.",
			"half": "I can do %s.",
			"no": "No.",
			"broke": "I'm broke myself.",
			"thanks": "Pleasure.",
			"done": "Leave",
		},
		"options": [
			{"id": &"leave", "label": "Leave"},
		],
	},
	&"base_cop": {
		"display_name": "Officer",
		"model": "res://assets/Characters/Cop_Base.glb",
		"tint": Color.WHITE,
		"height": 1.82,
		"walk_speed": 1.45,
		"max_health": 90.0,
		"greeting": ["Keep it moving.", "Don't give me a reason.", "Keep walking, smartass."],
		"ambient": [
			"Hands where I can see them.",
			"This block's been loud.",
			"Somebody's going to slip.",
		],
		## The police visit ([PoliceVisitEvent], [WorldEventCatalog]
		## `police_visit`): the lead officer's lines per beat (`visit_fine` and
		## `visit_refuse_fine` take the amount) and the player's replies.
		"visit_knock": ["Police! Open up!", "Police. We know you're in there.",
			"Open the door. We just want a word."],
		"visit_open": [
			"Police. We got a call about a disturbance at this address. Anything you want to tell us?",
			"Neighbours say it's been loud in here. Banging, people in and out. What's going on?",
			"Noise complaint. Third one this week. Talk to me.",
		],
		"visit_home": [
			"There you are. We've been waiting. Disturbance call at this address. Explain.",
			"This your place? Neighbours called it in. Loud, all hours. Talk.",
		],
		"visit_left": ["Alright. Keep it down.", "Fine. Don't make us come back.",
			"Have a good one. A quiet one."],
		"visit_press": [
			"Fine? I can hear something humming in there. Try again.",
			"Don't 'officer' me. Something's off here. Again.",
		],
		"visit_fine": ["Bullshit. That's a citation. %s.", "Nice story. Noise ordinance, %s. Pay up."],
		"visit_refuse_fine": ["Don't need a warrant for a noise citation. %s."],
		"visit_busted": ["That's it. Hands where I can see them!",
			"You're lying to my face. Step out. Now!"],
		"visit_bribed": ["...We were never here.", "Funny. The complaint just went away.",
			"Keep it quieter. And keep it coming."],
		"visit_short": ["You're short. Is this a joke?"],
		"visit_refused": ["Smart mouth. We'll be back with paper.", "No warrant. Today. See you soon."],
		"visit_gave_up": ["Nobody home. Let's go.", "We'll come back."],
		"visit_force": ["Last warning! We're coming in!"],
		"visit_replies": {
			"fine": "Everything's fine, officer.",
			"tv": "That was the TV. Action movie.",
			"neighbour": "Wrong door. It's the guy upstairs.",
			"bribe": "Maybe this settles it.",
			"refuse": "Got a warrant? No? Goodnight.",
			"done": "Leave",
		},
		## The cop stop ([CopStopEvent], [WorldEventCatalog] `cop_stop`): two
		## officers walk up to a player about their latest crime. `stop_open`
		## has the lead's opener per crime ([constant WorldEventCatalog.CRIMES]).
		"stop_hail": ["Hey. You. Hold up a sec.", "You there. Got a minute?", "Hold it right there, pal."],
		"stop_open": {
			"atm": [
				"Somebody cracked the ATM on the corner. Seen anything?",
				"ATM down the block got gutted. You know anything about that?",
			],
			"murder": [
				"Somebody left a body on the sidewalk. You see who did it?",
				"Man got killed around here. Witness says the guy looked a lot like you.",
			],
			"gang": [
				"Shots fired a few blocks over, one gangbanger down. Know anything?",
				"Somebody's been dropping street crews around here. That you?",
			],
			"cop": [
				"One of ours went down today. You wouldn't know anything, right?",
				"Somebody killed a cop around here. Think real hard before you answer.",
			],
			"assault": [
				"Guy got his face rearranged on this block. You see it?",
				"Somebody's been throwing hands around here. Seen anything?",
			],
			"car": [
				"Car got boosted off this street. Lock popped, gone. Know anything?",
				"Somebody jacked a ride around here. You been driving?",
			],
			"shoplift": [
				"Store clerk says somebody walked out without paying. Ring a bell?",
				"Shop down the road got lifted. Clerk gave us a description. Sound like anyone you know?",
			],
			"mugging": [
				"Somebody's been sticking up folks on this block. Heard anything?",
				"Lady got robbed at gunpoint around here. You see who?",
			],
			"break_in": [
				"Somebody popped a lock on a flat around here. Seen anyone with a pick?",
				"Break-in on this street. Door picked clean. Know anything?",
			],
		},
		"stop_follow": [
			"Uh-huh. So where were you an hour ago?",
			"Funny. Then why are you sweating? Where you been all day?",
			"Sure. Anybody who can vouch for you?",
		],
		"stop_cleared": ["Alright. Stay out of trouble.", "We'll be watching you. Move along.",
			"Get outta here. Don't make me see you twice."],
		"stop_arrest": ["Appreciate the honesty. Hands where I can see 'em.",
			"Well, that was easy. Turn around, hands up.", "Thanks for saving us the paperwork. You're done."],
		"stop_bribe_ok": ["I didn't see nothing. Neither did you.", "Pleasure doing business. Now walk.",
			"Case closed. Buy yourself some manners."],
		"stop_bribe_fail": ["You trying to buy a cop? Hands up. Now.", "Wrong cop, genius. Turn around."],
		"stop_short": ["You're short. Nice try."],
		"stop_run": ["Hey! Stop right there!", "We got a runner!", "Don't you walk away from me!"],
		"stop_replies": {
			"deny": "No idea what you're talking about.",
			"admit": "Yeah, that was me.",
			"bribe": "Here, for your trouble.",
			"answer": "Around. Minding my business.",
			"done": "Leave",
		},
		"options": [
			{"id": &"cop_chat", "label": "Just walking through"},
			{"id": &"leave", "label": "Leave"},
		],
	},
}


static func archetype(id: StringName) -> Dictionary:
	return ARCHETYPES.get(id, ARCHETYPES[&"wanderer"])


static func archetype_ids() -> Array:
	return ARCHETYPES.keys()


static func random_line(id: StringName, key: String) -> String:
	var data := archetype(id)
	var lines: Array = data.get(key, [])
	if lines.is_empty():
		return "..."
	return lines[randi() % lines.size()]


## Response text for a chosen option. Kept separate from the option list so the
## same option can produce different replies later.
static func response(archetype_id: StringName, option_id: StringName) -> String:
	match option_id:
		&"chat":
			if archetype_id == &"mafia":
				return "None of your business. Move."
			return random_line(archetype_id, "ambient")
		&"rumour":
			return "Third floor's been empty since the fire. Nobody talks about it."
		&"price_check":
			return "Scrap is scrap. Wire and gold pay best. Bring volume."
		&"who":
			return "He doesn't have a name you'd recognise. He has your address."
		&"sell_junk":
			return "Let's see it, then."
		&"pay_bill":
			return "Sensible."
		&"browse_shop":
			if archetype_id == &"hardware_vendor":
				return "Bolts, boards, boxes. Don't cheap out on the bench."
			if archetype_id == &"furniture_vendor":
				return "Couches, desks, fridge, shelves. You carry it."
			if archetype_id == &"clothing_vendor":
				return "Hats up top, coats below. Pick a colour before you pay."
			if archetype_id == &"skate_vendor":
				return "Street decks up front. Pick one that matches your knees."
			if archetype_id == &"pawn_vendor":
				return "All pre-owned. All tested. Mostly."
			if archetype_id == &"gardener":
				return "Pots, seeds, racks, jars. Don't drown the seedlings."
			if archetype_id == &"gun_vendor":
				return "Pistols, shotguns, rounds, vests. No refunds on brass."
			if archetype_id == &"blackmarket_vendor":
				return "Clean pieces, dirty prices. Buy a mask too. You've got a memorable face."
			if archetype_id == &"pizza_vendor":
				return "Slices, whole pies, something hot to drink."
			if archetype_id == &"grocery_vendor":
				return "Cans, noodles, meat, drinks. Grab a cart, pay at the till."
			if archetype_id == &"gaimania_zakaria":
				return "Racks. Small, medium, big. Printers I build, you bring the parts."
			return "Snacks and drinks. That's the menu."
		&"build_printers":
			return "Hand them over. Boards, sheet, scrap, paper. You take it when it's done."
		&"ask_gf":
			return "Buddy, how about you worry about getting a gf yourself?"
		&"restock":
			return "I don't sell printers. Bring boards, sheet metal, scrap, and paper, and ask me to build. You take it when it's done."
		&"open_sell":
			return "I don't buy. Parts go in the rack."
		&"cop_chat":
			return "Then keep walking. I see a gun out here, we have a problem."
	return "..."
