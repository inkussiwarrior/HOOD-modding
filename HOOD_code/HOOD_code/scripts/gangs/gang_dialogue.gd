class_name GangDialogue
extends RefCounted

## Text for gang contacts. Every lookup falls back to a generated line, so a
## new contact or job in the catalogs is playable before any of it is written.
##
## `intro` runs once, the first time you meet them. `offer` / `turn_in` are
## multi-page like [QuestDialogue]; `progress` is a single nudge while the job
## is still open.

const CONTINUE := &"gang_continue"
const CONTINUE_LABEL := "Continue"

const CONTACT_TALK := {
	&"kastel_soldier": {
		"intro": [
			"You're on trial. That's the polite word for it.",
			"Family name's Kastel. You eat when you work, and you work when I fucking say.",
			"Cars, mostly. Bring them to the yard and I put your name upstairs.",
		],
		"no_work": "Nothing for you right now. Come back when your name's worth a shit.",
		"day_off": "You did good today. I'll say so upstairs. Street's hot, so disappear till tomorrow.",
	},
	&"kastel_zakaria": {
		"intro": [
			"Tino said you'd show. Door's open. That's the whole favour.",
			"I don't sell printers. You bring the materials, I build. Boards and sheet metal, mostly.",
			"Ask me to build and I'll show you what I can make. Ninety seconds a printer.",
		],
		"no_work": "No materials, no printer. That's the whole fucking menu.",
		"day_off": "Bench is running. Come back when it isn't.",
	},
	&"kastel_sergeant": {
		"intro": [
			"Malek. I run the corners Tino stands on.",
			"He says you finish what you start. Around here that's a goddamn miracle.",
			"Keep your mouth shut and your coat closed. That's how you stay useful.",
		],
		"no_work": "Nothing on the books today. Enjoy it.",
		"day_off": "You earned a night off. Don't make me come looking. Tomorrow.",
	},
	&"kastel_dealer": {
		"intro": [
			"Bones. I don't exist, and neither does this conversation.",
			"Malek vouched, so I'll deal with you. Cars, parts, anything that shouldn't have a name on it.",
		],
		"no_work": "Come back with something worth moving. Not this shit.",
		"day_off": "You've moved enough for one day. Fuck off before somebody sees us together.",
	},
	&"kastel_lieutenant": {
		"intro": [
			"Luka. I sit between Malek's corners and Dedan's crews.",
			"Heists, the waterline, the loud stuff, that's later. Today you learn who I am.",
			"Stay useful and Dedan hears your name the right way.",
		],
		"no_work": "Nothing at this level today. Don't hover.",
		"day_off": "That's enough noise for one day. Come back tomorrow.",
	},
	&"kastel_leader": {
		"intro": [
			"Dedan. Four crews, one voice, and it's mine.",
			"Luka's corners are small work. What I need done makes the news.",
			"Do it clean and the old man learns your face. Do it dirty and I learn where you sleep.",
		],
		"no_work": "Nothing at this level today. Don't waste my fucking time.",
		"day_off": "That's the list. Go home. Tomorrow I might have something that matters.",
	},
	&"kastel_street_boss": {
		"intro": [
			"Vito. The waterline, the block, the quiet.",
			"Dedan sends me the people he's sick of babysitting. Congratulations.",
		],
		"no_work": "The street is settled. Enjoy it.",
		"day_off": "Go home. I'll have something when the block needs it.",
	},
	&"kastel_consigliere": {
		"intro": [
			"Sera. Sit down. The shouting stays on the street.",
			"Vito keeps the block. I keep the Family from eating itself.",
		],
		"no_work": "No counsel today. That's a good day.",
		"day_off": "The table is closed. Tomorrow, if you still belong here.",
	},
	&"kastel_underboss": {
		"intro": [
			"Ivo. The books, the chairs, the one above me.",
			"Casino comes later. Today you learn how the Family actually runs.",
		],
		"no_work": "The books are quiet. Leave them that way.",
		"day_off": "That's the ledger for today. Come back tomorrow.",
	},
	&"kastel_boss": {
		"intro": [
			"Sit. You've bled for this Family, so you get a chair.",
			"Dedan handles streets. I handle the city. Different arithmetic.",
			"From here, you don't ask for work. You ask for people, and I lend them.",
		],
		"no_work": "The Family is quiet. That is how I like it.",
		"day_off": "The Family is settled for today. Come back tomorrow if you want to stay useful.",
	},
}

const JOB_TALK := {
	&"kastel_soldier_atm": {
		"offer": [
			"BRANK boxes still spit cash if you know how to open them.",
			"Six picks. Gut three boxes. Bring me thirty. Keep the rest.",
		],
		"progress": "Three boxes. Thirty in my hand. So far I've got jack shit.",
		"turn_in": [
			"That's the cut. You kept your hands.",
			"Upstairs notices people who can open a box.",
		],
	},
	&"kastel_soldier_circuit": {
		"offer": [
			"One board. That's it. Bench work, not street work.",
			"Dumpsters hold the guts if you don't have parts. Come back with the board.",
		],
		"progress": "Still waiting on that board.",
		"turn_in": [
			"That's hardware. Zakaria eats this stuff.",
			"Keep cooking and the Family starts talking printers.",
		],
	},
	&"kastel_soldier_wheels": {
		"offer": [
			"The yard always needs wheels. Nobody asks where they came from.",
			"Pick a lock, drive it in, park it in the Kastel yard. You get paid on the spot.",
		],
		"progress": "Still no car in my yard. The fuck are you doing?",
		"turn_in": [
			"Nice ride. It won't look like that by morning.",
			"Bring me another when you're short. I never get tired of cars.",
		],
	},
	&"kastel_soldier_weed": {
		"offer": [
			"Three packs. Don't stand on my corner with them.",
			"Anyone walking will take one if you ask. Come back empty.",
		],
		"progress": "You still smell like product. Move it, for fuck's sake.",
		"turn_in": [
			"Streets are quieter when the packs are gone.",
			"Small money. That's how it starts.",
		],
	},
	&"kastel_soldier_product": {
		"offer": [
			"This brick does not stay on you.",
			"Walk it into the Family yard and leave it. Don't get clever.",
		],
		"progress": "The yard is still waiting on that brick.",
		"turn_in": [
			"It's off the street. That's all I asked.",
			"Keep walking like that and Malek will know your name.",
		],
	},
	&"harbour_soldier_atm": {
		"offer": [
			"Same boxes Kastel uses. We just get there first, 'cause they're slow as shit.",
			"Open one, bring me thirty. Pocket whatever's left.",
		],
		"progress": "Still waiting on a gutted box and my cut. Don't make me come find you.",
		"turn_in": [
			"That's the Harbour way. Fast and quiet.",
			"Don't flash it near the plaza.",
		],
	},
	&"harbour_soldier_weed": {
		"offer": [
			"Three packs. Citizens buy if you ask like it's nothing.",
			"Don't sell them next to Tino. That's how people get shot in the face.",
		],
		"progress": "Packs still in your coat. Move them.",
		"turn_in": [
			"Good. That's garage money.",
			"We have more when you're empty.",
		],
	},
	&"harbour_soldier_product": {
		"offer": [
			"Brick goes to our yard, not theirs.",
			"Walk it in and drop it. That's the whole errand.",
		],
		"progress": "Yard's still light one brick.",
		"turn_in": [
			"Stashed. You can forget the walk.",
			"Keep this up and someone above me starts asking.",
		],
	},
	&"kastel_sergeant_breach": {
		"offer": [
			"Harbour keep a flat they think we don't know about. Cute.",
			"Walk in. Leave one of them on the floor. I want them to understand the door doesn't lock.",
		],
		"progress": "The flat. The door. One of them down. Which part is hard?",
		"turn_in": [
			"They spent all morning moving out. Good.",
			"You've got standing with the Family now. Use it carefully.",
		],
	},
	## Bones's bulk order ([BulkOrder]). `offer` leads on to the terms
	## screen ([method bulk_terms_line]); `deal` closes the handshake, the
	## `push_*` lines answer a push for a better price.
	&"kastel_dealer_bulk": {
		"offer": [
			"Half this city works nights and the other half can't sleep 'cause of the first half. Everybody wants something to take the edge off.",
			"My knees are too old for corners. I buy big, the kids sell small uptown, and nobody has to see my face.",
		],
		"deal": "Tomorrow night, latest. After that my cousin's bathtub crop starts looking real good.",
		"push_yes": "Ha. You've got balls. Fine, a little more a jar. Don't tell anybody I went soft.",
		"push_trim": "At that price? Then I take less. My money doesn't grow in a pot. Yours does.",
		"push_walk": "You know what? Fuck this. Go sell it to the pigeons. Come see me tomorrow.",
		"progress": "That's not the count. I don't do layaway, this isn't a fucking furniture store.",
		"turn_in": [
			"Smells like rent money. Half the block's gonna be giggling by Friday.",
			"Keep it coming. Cops round here can't smell anything but their own coffee.",
		],
	},
}


static func intro_pages(contact: StringName) -> PackedStringArray:
	var pages := _pages(CONTACT_TALK.get(contact, {}), "intro")
	if not pages.is_empty():
		return pages
	var out := PackedStringArray()
	out.append("%s. %s." % [
		ContactCatalog.display_name(contact),
		GangCatalog.display_name(ContactCatalog.gang_of(contact)),
	])
	out.append("Do the work, don't ask questions, and we'll get along.")
	return out


static func greeting(contact: StringName) -> String:
	var lines: Array = ContactCatalog.contact(contact).get("greeting", [])
	if lines.is_empty():
		return "What."
	return str(lines[randi() % lines.size()])


static func no_work_line(contact: StringName) -> String:
	var data: Dictionary = CONTACT_TALK.get(contact, {})
	var text := String(data.get("no_work", ""))
	if text.is_empty():
		return "Nothing for you right now."
	return text


static func day_off_line(contact: StringName) -> String:
	var data: Dictionary = CONTACT_TALK.get(contact, {})
	var raw: Variant = data.get("day_off", "")
	if typeof(raw) == TYPE_ARRAY:
		var lines: Array = raw
		if not lines.is_empty():
			return str(lines[randi() % lines.size()])
	var text := String(raw)
	if not text.is_empty():
		return text
	return "You did right by us today. I'll put a word in. Street's hot, so come back tomorrow."


static func offer_pages(job: StringName) -> PackedStringArray:
	var pages := _pages(JOB_TALK.get(job, {}), "offer")
	if not pages.is_empty():
		return pages
	var out := PackedStringArray()
	out.append("%s. %s" % [GangJobs.title(job), GangJobs.summary(job)])
	return out


static func progress_line(job: StringName) -> String:
	var data: Dictionary = JOB_TALK.get(job, {})
	var text := String(data.get("progress", ""))
	if text.is_empty():
		return "%s. Not finished." % GangJobs.title(job)
	return text


static func turn_in_pages(job: StringName) -> PackedStringArray:
	var pages := _pages(JOB_TALK.get(job, {}), "turn_in")
	if not pages.is_empty():
		return pages
	var out := PackedStringArray()
	out.append("Done, then. The Family noticed.")
	return out


## A single line of [param job]'s talk under [param key], or "".
static func bulk_line(job: StringName, key: String) -> String:
	var data: Dictionary = JOB_TALK.get(job, {})
	return String(data.get(key, ""))


## Bones's quote on the bulk terms screen.
static func bulk_terms_line(jars: int, price: int) -> String:
	return Loc.plural("%d jar, %s a jar. Tomorrow night, latest.",
		"%d jars, %s a jar. Tomorrow night, latest.", jars) % [jars, GameState.format_money(price)]


## His answer to a push ([constant BulkOrder.PUSH_YES] / `TRIM` / `WALK`).
static func bulk_push_line(job: StringName, result: StringName) -> String:
	var line := bulk_line(job, "push_%s" % result)  # NO_TRANSLATE
	return line if not line.is_empty() else no_work_line(GangJobs.contact_of(job))


static func continue_options() -> Array:
	return [
		{"id": CONTINUE, "label": CONTINUE_LABEL},
		{"id": &"leave", "label": "Leave"},
	]


static func _pages(data: Dictionary, key: String) -> PackedStringArray:
	var out := PackedStringArray()
	for line: Variant in data.get(key, []):
		out.append(str(line))
	return out
