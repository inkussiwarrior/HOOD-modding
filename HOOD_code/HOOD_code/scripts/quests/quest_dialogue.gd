class_name QuestDialogue
extends RefCounted

## Multi-page NPC talks tied to household quest flags.
##
## Add a talk here. Npc asks QuestLog which one to start. `auto_on_talk`
## replaces the greeting when the talk is available. Otherwise `option` is
## inserted into that NPC's reply list. `grant` runs once on the last page.
##
## Match a regular NPC with `npc` (archetype) or a contact with `contact`.
##
## Talk row:
##   `npc` (archetype) or `contact` (ContactCatalog id) — who says it.
##   `auto_on_talk` — replaces the greeting while available.
##   `option` — `{id, label, mark}` reply row inserted before Leave.
##   `start_if` / `block_if` — QuestLog flags. `require_rank`, `require_contact`,
##   `require_jobs` — optional gates.
##   `complete` — flags marked done on the last page. `grant` — items handed
##   over. `grant_toast`, `grant_cash`, `grant_lead`, `respect`.
##   `consume` — items taken from the talker on the last page. Each row is
##   `{id, count}` or `{any: [{id, count}, ...]}` (first one they can cover).
##   `short_line` — said instead of page one when `consume` can't be paid.
##   `grant_all` — rows handed to every connected player (`grant_all_toast`).
##   `tip` — [TipWindow] id shown to everyone once the talk is done.
##   `overflow` — `printer_table`: a `grant` the talker's bag can't hold goes
##   on the HQ [PrinterTable] instead of the floor, with `overflow_toast`;
##   `overflow_row` is the quest row that pins it (ticked off silently when
##   it all fits).
##   `lines` — one page per entry.
##
## The story talks below check off the "Talk to ..." rows in [QuestCatalog].
## Only one of them is ever available at a time (`start_if` / `block_if`).

# Dialogue voice (all NPC lines, calls and talks; the owner's own lines set it):
# - People talk about the city, the family, the Harbour Boys and the player,
#   never about the game: no menus, tabs, apps, buttons, markers, meters,
#   upgrades screens or rules ("cars get you arrested").
# - Point at the next thing the way a person would: a place, a person, a thing
#   ("go see our contact at the black market", "the planning room upstairs"),
#   never a UI step ("open the Mission Planner, press START").
# - A line exists because something happened in the world, not because a
#   feature changed. If a line only makes sense to someone who read the patch
#   notes, cut it.
# - Short, blunt, a bit funny. Swearing is fine; keep it at the level Tino
#   already uses. Numbers only when a person would say them (rent, a price,
#   "two boards and three sheets").

const CONTINUE := &"quest_continue"
const CONTINUE_LABEL := "Continue"

const TINO := &"kastel_soldier"
## Cash Tino hands the talker for the First Job's gear (`tino_heist`).
const HEIST_FRONT := 500
const ZAKARIA := &"kastel_zakaria"

## Story phone calls. An objective row with `call: <id>` rings every phone
## (PICK UP only) once the player has been in control for a few seconds;
## whoever picks up hears `lines` and checks `complete` off for the house.
##   `caller` — name on the incoming-call screen.
##   `delay` — seconds of play before it rings (default [constant QuestLog.CALL_DELAY]).
const CALLS: Dictionary = {
	# Pack It Up: a few seconds after the household's first dried buds.
	&"gardener_pack_call": {
		"caller": "The Gardener",
		"delay": 4.5,
		"complete": [&"pack_call"],
		"lines": [
			"Yo big boy, I forgot to tell you something. Visit me at my usual place",
		],
	},
	&"tino_call": {
		"caller": "Tino",
		"complete": [&"open_call"],
		"lines": [
			"It's Tino, Hope you're enjoying your crib, I got some shit for you to handle. "
				+ "Grab the lockpicks I left in the drawer and walk your ass over to the HQ",
		],
	},
	&"tino_raid_call": {
		"caller": "Tino",
		"complete": [&"raid_call"],
		"lines": [
			"Rumors spread around faster than a wildfire.",
			"Harbour boys notice the shit you do in the city and want their revenge.",
			"Get over there and make them regret it. Nobody walks off with our shit.",
		],
	},
	&"tino_shop_call": {
		"caller": "Tino",
		"complete": [&"shop_call"],
		"lines": [
			"Harbour came for your place and went home in bags. My mother noticed.",
			"Printers are loud. A shop makes clean money with a receipt. Cops love a receipt.",
			"Planning room's got shops for sale. Buy one Harbour ain't squeezing.",
		],
	},
	&"tino_grow_call": {
		"caller": "Tino",
		"complete": [&"grow_call"],
		"lines": [
			"Heard the till sang. That's the sound of money with a fucking alibi.",
			"Don't blow it on sneakers. Put it back in the shop: better deals, faster deliveries, more shelves on the floor.",
			"More shelves, more shit to buy, more idiots buying it. That's economics. Look it up.",
		],
	},
	# Dirty Tricks: the owner's rundown (rigged Family cars, a job nobody else
	# could handle), then the second briefing once the cars are clean.
	&"tino_tricks_call": {
		"caller": "Tino",
		"complete": [&"tricks_call"],
		"lines": [
			"I heard rumours those Harbour motherfuckers rigged a few of the Family's cars with trap bombs.",
			"Tough job. Nobody else could handle it, so it's yours. Plan it in the planning room.",
			"Pull this off and you save all our asses. Mine included. Especially mine.",
		],
	},
	&"tino_vans_call": {
		"caller": "Tino",
		"complete": [&"tricks_vans_call"],
		"lines": [
			"Cars are clean and nobody went up in smoke. Fuckin' beautiful.",
			"Now Harbour's loading up cash to buy out a whole block. Every business on it gets bribed.",
			"Their vans sit on Depot Lane with guards on them. Bring a piece and take that money out of their hands.",
		],
	},
	# Clean Money: the ATM's weekly cap is why; the laundromat is the answer.
	&"tino_clean_call": {
		"caller": "Tino",
		"complete": [&"clean_call"],
		"lines": [
			"We're making more cash than the ATM wants to see. Ten grand a week and that machine starts asking questions.",
			"Before we hit that wall, buy a laundromat. Dirty money in, clean money out. Easiest wash in town.",
			"Spin Cycle's for sale. Twenty-two and a half grand. Save it up and it's ours.",
		],
	},
}

const TALKS: Dictionary = {
	&"tino_intro": {
		"contact": TINO,
		"auto_on_talk": true,
		"start_if": [&"open_picks"],
		"block_if": [&"intro_tino"],
		"complete": [&"intro_tino"],
		"tip": &"phone_jobs",
		"lines": [
			"There he is!",
			"I hope you settled in just fine. Unfortunatly for you, that lil garage we got you is not free.",
			"So get your ass up and start looking for a job. I'll get you some contacts that pay with cash. "
				+ "Make sure to deposit your cash to a bank. We gotta write your crib off if you know what I mean.",
		],
	},
	# Straight after rent (Stolen Goods is gone). Tino fronts the gear money:
	# rent leaves the bank empty, and the black market wants pocket cash
	# (gas <= $80, a pistol $310, rounds $1), so $500 gets a broke crew to the job.
	&"tino_heist": {
		"contact": TINO,
		"auto_on_talk": true,
		"start_if": [&"intro_rent"],
		"block_if": [&"heist_talk"],
		"complete": [&"heist_talk"],
		"grant": [{"id": &"lockpick", "count": 3}],
		"grant_cash": HEIST_FRONT,
		"grant_toast": "Tino hands you $500 and 3 lockpicks for the gear.",
		"lines": [
			"Rent's paid. Look at you, a functioning adult. Now we do real work.",
			"Harbour motherfuckers keep a stash room in the underpass with our shit in there. Great opportunity for you to prove yourself.",
			"But you don't walk in there with your dick in your hand. You gotta prepare. "
				+ "Go visit our contact at the black market building and get yourself some shit.",
			"Here's five hundred and some picks."
				+ "Tell them Tino sent you, they will get you settled.",
			"You will also need a Van. The amount of our shit that's laying there won't fit in your ass.",
			"Don't forget to fill up the Van on your way back."
				+ "Nothing says amateur like a getaway van running on fumes.",
			"Also, feel free to use our planning room and get familiar with our systems. "
				+ "Don't dissapoint the family broski.",
		],
	},
	&"tino_heist_done": {
		"contact": TINO,
		"auto_on_talk": true,
		"start_if": [&"heist_done"],
		"block_if": [&"heist_return"],
		"complete": [&"heist_return"],
		"lines": [
			"Cash in the bank and nobody in cuffs. Fuckin' beautiful.",
			"From here on you stand on your own feet.",
			"Next time you get dropped on a job, nobody's going back in for your shit. It stays on the floor with you.",
			"So spend some of that on better toys. The family opened up the good stuff for you. Go look in the planning room.",
		],
	},
	&"tino_estate": {
		"contact": TINO,
		"auto_on_talk": true,
		"start_if": [&"heist_return"],
		"block_if": [&"estate_talk"],
		"complete": [&"estate_talk"],
		"lines": [
			"Money sitting in a bank is just paper getting bored.",
			"You don't need a fancy flat. You got that garage. "
				+ "Bed in the corner, business in the middle.",
			"Ever grown anything? A few plants, a lamp, and they pay the rent for you.",
			"The Gardener down in the sewers sets people up. Tell him Tino sent you, and don't stare. He hates that.",
			"You want more property down the line, the planning room's got listings. Don't go buying a fucking castle.",
		],
	},
	&"gardener_kit": {
		"npc": &"gardener",
		"auto_on_talk": true,
		"start_if": [&"estate_talk"],
		"block_if": [&"grow_kit"],
		"complete": [&"grow_kit"],
		"grant": [
			{"id": &"canabis_pot_empty", "count": 1},
			{"id": &"canabis_soil", "count": 1},
			{"id": &"canabis_seed", "count": 1},
			{"id": &"canabis_jerrycan", "count": 1},
			{"id": &"canabis_light", "count": 1},
			{"id": &"canabis_dry_rack", "count": 1},
		],
		"grant_toast": "The Gardener hands you a starter kit and a drying rack.",
		"lines": [
			"Tino's kid? Shit, he said you'd be taller. Starter kit's yours.",
			"Pot, soil, a seed, water and a lamp. The lamp needs juice, so grab two wires at the hardware store.",
			"Drying rack too. Buds go on it when they're cut, not in your pocket.",
			"Pot, soil, seed, in that order. Keep it wet, keep it lit. Cop asks, they're tomatoes.",
		],
	},
	&"tino_printers": {
		"contact": TINO,
		"auto_on_talk": true,
		"start_if": [&"grow_power"],
		"block_if": [&"printer_talk"],
		"complete": [&"printer_talk"],
		"grant_lead": ZAKARIA,
		"lines": [
			"Lamp's on? Good. Weed pays, but it pays slow.",
			"Real money prints itself. Go see Zakaria, upstairs in the planning room. He builds money printers.",
			"He does the building, you do the running around. Don't touch his shit and don't call him Zak.",
		],
	},
	&"zakaria_meet": {
		"contact": ZAKARIA,
		"auto_on_talk": true,
		"start_if": [&"printer_talk"],
		"block_if": [&"printer_meet"],
		"complete": [&"printer_meet"],
		"lines": [
			"Tino's kid. He said you'd show up looking lost. You do.",
			"You want two printers. Each one takes two circuit boards and three sheets of metal.",
			"Sheet metal's in every dumpster on the block. People throw out gold, I swear to God.",
			"Boards you make yourself. The hardware store sells a bench and the components. One sheet and two components a board.",
			"Got it all? Bring it here and I'll build. Ninety seconds a printer. No refunds.",
		],
	},
	&"zakaria_rack": {
		"contact": ZAKARIA,
		"auto_on_talk": true,
		"start_if": [&"printer_build"],
		"block_if": [&"printer_rack"],
		"complete": [&"printer_rack"],
		"grant": [
			{"id": &"money_printer_rack_small", "count": 1},
			{"id": &"circuit_splitter", "count": 1},
			{"id": &"circuit_wire", "count": 2},
		],
		"grant_toast": "Zakaria hands you a printer rack, a splitter and 2 wires.",
		# A full bag: the kit goes on the HQ printer table instead of the floor
		# (QuestLog._grant_overflow) and Pick up the rack shows the way.
		"overflow": &"printer_table",
		"overflow_row": &"printer_rack_take",
		"overflow_toast": "Your pockets are full. Zakaria put the rack, the splitter and the wires on the printer table.",
		"lines": [
			"Done. Two printers, warm off the bench. They're on the table.",
			"Take a rack too. Printers sit on the shelves, and the rack needs power.",
			"Your fuse box takes one plug and your lamp's hogging it. Splitter, two wires. You're welcome.",
		],
	},
	&"tino_raid_done": {
		"contact": TINO,
		"auto_on_talk": true,
		"start_if": [&"flat_defend"],
		"block_if": [&"raid_report"],
		"complete": [&"raid_report"],
		"lines": [
			"Heard Harbour went home a few guys short. Fuckin' beautiful.",
			"What's ours stays ours. Anybody else wants it, they can come try. Keep your iron close.",
		],
	},
	&"tino_shop_done": {
		"contact": TINO,
		"auto_on_talk": true,
		"start_if": [&"grow_till"],
		"block_if": [&"grow_report"],
		"complete": [&"grow_report"],
		"lines": [
			"A real business. Shelves, a till, a guy who mops. I'm almost proud. Don't make it weird.",
			"Keep the shelves full and the till empty, and that place pays while you sleep.",
			"Want bigger? There's more shops listed in the planning room. Buy the block. Just don't put your face on the sign.",
		],
	},
}


static func talk(id: StringName) -> Dictionary:
	return TALKS.get(id, {})


static func talk_ids() -> Array:
	return TALKS.keys()


static func call_data(id: StringName) -> Dictionary:
	return CALLS.get(id, {})


static func call_lines(id: StringName) -> PackedStringArray:
	var out := PackedStringArray()
	for line: Variant in call_data(id).get("lines", []):
		out.append(str(line))
	return out


static func _matches(data: Dictionary, archetype: StringName, contact: StringName) -> bool:
	var want_contact := StringName(data.get("contact", &""))
	if want_contact != &"":
		return contact != &"" and want_contact == contact
	return StringName(data.get("npc", &"")) == archetype


static func auto_talk_id(archetype: StringName, contact: StringName = &"") -> StringName:
	for id: Variant in TALKS:
		var data: Dictionary = TALKS[id]
		if not _matches(data, archetype, contact):
			continue
		if not bool(data.get("auto_on_talk", false)):
			continue
		if not QuestLog.talk_available(StringName(id)):
			continue
		return StringName(id)
	return &""


static func talk_for_option(archetype: StringName, option_id: StringName,
		contact: StringName = &"") -> StringName:
	for id: Variant in TALKS:
		var data: Dictionary = TALKS[id]
		if not _matches(data, archetype, contact):
			continue
		var option: Variant = data.get("option", {})
		if typeof(option) != TYPE_DICTIONARY:
			continue
		if StringName((option as Dictionary).get("id", &"")) != option_id:
			continue
		if QuestLog.talk_available(StringName(id)):
			return StringName(id)
	return &""


## Extra reply rows for this NPC, inserted before Leave.
static func extra_options(archetype: StringName, contact: StringName = &"") -> Array:
	var out: Array = []
	for id: Variant in TALKS:
		var data: Dictionary = TALKS[id]
		if not _matches(data, archetype, contact):
			continue
		if bool(data.get("auto_on_talk", false)):
			continue
		var option: Variant = data.get("option", {})
		if typeof(option) != TYPE_DICTIONARY:
			continue
		if QuestLog.talk_available(StringName(id)):
			out.append((option as Dictionary).duplicate())
	return out


static func merged_options(archetype: StringName, contact: StringName = &"") -> Array:
	var base: Array = DialogueBank.archetype(archetype).get("options", [])
	var extra := extra_options(archetype, contact)
	if extra.is_empty():
		return base.duplicate()
	var out: Array = []
	for entry: Variant in base:
		var row := entry as Dictionary
		if row != null and StringName(row.get("id", &"")) == &"leave":
			out.append_array(extra)
		out.append(entry)
	if extra.size() > 0 and out.size() == base.size():
		out.append_array(extra)
	return out


static func continue_options() -> Array:
	return [
		{"id": CONTINUE, "label": CONTINUE_LABEL},
		{"id": &"leave", "label": "Leave"},
	]


static func lines(id: StringName) -> PackedStringArray:
	var data := talk(id)
	var raw: Array = data.get("lines", [])
	var out := PackedStringArray()
	for line: Variant in raw:
		out.append(str(line))
	return out
