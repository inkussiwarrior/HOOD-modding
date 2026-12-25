class_name ShopPerkTreeView
extends PerkTreeView

## The same skill-tree canvas as perks.bat, for one shop's upgrades
## (TILL OS Upgrades.exe): one column per [method StoreCatalog.perks_for] row
## (the sales perks, or a laundering front's laundering perks), one card per
## level, top to bottom. A perk with an `after` ([method StoreCatalog.perk_requires])
## goes under that perk's cards in its column (the EMPLOYEE column: Hire
## Employee, Stocking Speed, Auto Restock). Node ids are "perk:level".

const KIND_SHOP := &"shop"

var business: StringName = &""
var _cols: Array[Dictionary] = []
## Whether [member _cols] were built for a laundering front.
var _cols_launder := false


func _columns() -> Array[Dictionary]:
	var launder := TurfCatalog.is_launder(business)
	if not _cols.is_empty() and _cols_launder != launder:
		_cols.clear()
		_fitted = false
	_cols_launder = launder
	if _cols.is_empty():
		for spec: Dictionary in StoreCatalog.perks_for(business):
			var perks: Array = []
			for level in int(spec["levels"]):
				perks.append({
					"id": node_id(StringName(spec["id"]), level + 1),
					"name": String(spec["name"]),
					"blurb": String(spec["blurb"]),
				})
			# Bought after another perk: its cards hang under that one's.
			var after := StoreCatalog.perk_requires(StringName(spec["id"]))
			var host := _column_of(after) if after != &"" else {}
			if not host.is_empty():
				(host["perks"] as Array).append_array(perks)
				continue
			# The column head: HoodTranslation matches the ALL CAPS name.
			_cols.append({"id": spec["id"], "name": String(spec["name"]).to_upper(), "kind": KIND_SHOP,
				"perks": perks, "perk": spec["id"]})
	return _cols


## The column (being built) that holds [param perk]'s cards, or {}.
func _column_of(perk: StringName) -> Dictionary:
	var want := String(node_id(perk, 1))
	for col: Dictionary in _cols:
		for row: Dictionary in col.get("perks", []):
			if String(row.get("id", "")) == want:
				return col
	return {}


static func node_id(perk: StringName, level: int) -> StringName:
	return StringName("%s:%d" % [perk, level])


## [perk, level] of a node id.
static func split(id: StringName) -> Array:
	var parts := String(id).split(":")
	if parts.size() != 2:
		return [&"", 0]
	return [StringName(parts[0]), parts[1].to_int()]


func _owned(id: StringName) -> bool:
	var parts := split(id)
	return Stores != null and Stores.perk_level(business, parts[0]) >= int(parts[1])


func _price(id: StringName) -> int:
	var parts := split(id)
	return StoreCatalog.perk_cost(parts[0], int(parts[1]) - 1)


## The card above [param id]: its perk's level before, or for a first level
## the last card of the perk it is bought after (Stocking Speed under Hire Employee).
func _previous(id: StringName) -> StringName:
	var parts := split(id)
	if int(parts[1]) > 1:
		return node_id(parts[0], int(parts[1]) - 1)
	var after := StoreCatalog.perk_requires(parts[0])
	if after == &"":
		return &""
	return node_id(after, maxi(1, int(StoreCatalog.perk(after).get("levels", 1))))


func _is_soon(_id: StringName) -> bool:
	return false


func _is_default(_id: StringName) -> bool:
	return false


## The translated name and the level in Roman numerals ("Bessere Margen II").
func _node_name(row: Dictionary) -> String:
	var parts := split(StringName(row.get("id", &"")))
	var spec := StoreCatalog.perk(parts[0])
	# A one-card branch (Hire Employee) has no level to number.
	if int(spec.get("levels", 0)) == 1:
		return Loc.text(String(spec.get("name", "")))
	return "%s %s" % [Loc.text(String(spec.get("name", ""))), _roman(int(parts[1]))]


## English; the base card draws it through [method Loc.text] (template match).
func _effect_line(row: Dictionary, _kind: StringName) -> String:
	var parts := split(StringName(row.get("id", &"")))
	return StoreCatalog.perk_effect_at(parts[0], int(parts[1]))


## Each line translates on its own (the joined text matches no msgid).
func _tooltip_for(id: StringName) -> String:
	var parts := split(id)
	var spec := StoreCatalog.perk(parts[0])
	# TRANSLATORS: shop upgrade tooltip, first line: the upgrade's name and its level (Better Margins level 2).
	var head := Loc.text("%s level %d") % [Loc.text(String(spec.get("name", ""))), int(parts[1])]
	var gain := Loc.text(StoreCatalog.perk_effect(parts[0], float(spec.get("step", 0.0))))
	# TRANSLATORS: shop upgrade tooltip, last line: what every level adds, %s is a line like "+10% profit per sale".
	var each := Loc.text("Each level: %s") % gain
	if spec.has("costs"):
		# Laundering perks: what this level gives ("$5500 per batch").
		each = Loc.text(StoreCatalog.perk_effect_at(parts[0], int(parts[1])))
	# A one-card perk (the EMPLOYEE column) has no level to name.
	if int(spec.get("levels", 0)) == 1:
		head = Loc.text(String(spec.get("name", "")))
	if parts[0] == StoreCatalog.PERK_EMPLOYEE:
		if Stores != null and Stores.employee_hired(business):
			# TRANSLATORS: shop upgrade tooltip, the hired employee's name (as the player typed it).
			each = Loc.text("Hired: %s") % Stores.employee_name(business)
	var out := "%s\n%s\n%s" % [head, Loc.text(String(spec.get("blurb", ""))), each]
	if not _owned(id) and _previous(id) != &"" and not _owned(_previous(id)):
		out += "\n\n" + Loc.text("Buy the level above first.")
	return out


func _draw_icon(area: Rect2, row: Dictionary, _kind: StringName, state: int) -> void:
	var ink := UITheme.ACCENT if state <= 1 else UITheme.TEXT_MUTED
	var c := area.get_center()
	var s := area.size.x
	match StringName(split(StringName(row.get("id", &"")))[0]):
		StoreCatalog.PERK_PROFIT:
			var font := UITheme.font_title()
			var gs := int(area.size.y * 0.95)
			var w := font.get_string_size("$", HORIZONTAL_ALIGNMENT_LEFT, -1, gs).x
			draw_string(font, Vector2(c.x - w * 0.5, c.y + gs * 0.33), "$", HORIZONTAL_ALIGNMENT_LEFT, -1, gs, ink)
		StoreCatalog.PERK_LAUNDER_LIMIT:
			# Three bills stacked, the top one marked.
			for i in 3:
				var y := c.y + s * (0.22 - 0.16 * i)
				draw_rect(Rect2(Vector2(c.x - s * 0.4 + s * 0.04 * i, y - s * 0.1), Vector2(s * 0.76, s * 0.2)), ink, i == 2, 2.0 if i < 2 else -1.0)
		StoreCatalog.PERK_LAUNDER_SPEED:
			# A washer door with a clock hand in the glass.
			draw_arc(c, s * 0.4, 0.0, TAU, 24, ink, 2.0, true)
			draw_arc(c, s * 0.26, 0.0, TAU, 20, ink, 2.0, true)
			draw_line(c, c + Vector2(0.0, -s * 0.2), ink, 2.0, true)
			draw_line(c, c + Vector2(s * 0.15, 0.0), ink, 2.0, true)
		StoreCatalog.PERK_EMPLOYEE:
			# A person carrying a box.
			draw_circle(c + Vector2(-s * 0.12, -s * 0.28), s * 0.11, ink)
			draw_arc(c + Vector2(-s * 0.12, s * 0.3), s * 0.22, PI, TAU, 12, ink, 2.0, true)
			draw_rect(Rect2(c + Vector2(-s * 0.02, -s * 0.08), Vector2(s * 0.4, s * 0.3)), ink, false, 2.0)
			draw_line(c + Vector2(-s * 0.02, s * 0.02), c + Vector2(s * 0.38, s * 0.02), ink, 1.5, true)
		StoreCatalog.PERK_STOCK_SPEED:
			# A box with speed lines trailing it.
			draw_rect(Rect2(c + Vector2(-s * 0.05, -s * 0.2), Vector2(s * 0.42, s * 0.38)), ink, false, 2.0)
			draw_line(c + Vector2(-s * 0.05, -s * 0.06), c + Vector2(s * 0.37, -s * 0.06), ink, 1.5, true)
			for i in 3:
				var y := c.y + s * (-0.12 + 0.12 * i)
				draw_line(Vector2(c.x - s * 0.42, y), Vector2(c.x - s * 0.14, y), ink, 2.0, true)
		StoreCatalog.PERK_AUTO_RESTOCK:
			# A box inside a circling arrow.
			draw_arc(c, s * 0.4, -PI * 0.35, PI * 1.45, 20, ink, 2.0, true)
			var tip := c + Vector2(cos(-PI * 0.35), sin(-PI * 0.35)) * s * 0.4
			draw_colored_polygon(PackedVector2Array([tip + Vector2(-s * 0.12, -s * 0.04),
				tip + Vector2(s * 0.06, -s * 0.12), tip + Vector2(s * 0.04, s * 0.08)]), ink)
			draw_rect(Rect2(c + Vector2(-s * 0.17, -s * 0.15), Vector2(s * 0.34, s * 0.3)), ink, false, 2.0)
		StoreCatalog.PERK_DELIVERY:
			# A van: box body, cab, two wheels.
			draw_rect(Rect2(c + Vector2(-s * 0.42, -s * 0.2), Vector2(s * 0.5, s * 0.32)), ink, false, 2.0)
			draw_rect(Rect2(c + Vector2(s * 0.1, -s * 0.06), Vector2(s * 0.3, s * 0.18)), ink, false, 2.0)
			draw_circle(c + Vector2(-s * 0.24, s * 0.18), s * 0.08, ink)
			draw_circle(c + Vector2(s * 0.26, s * 0.18), s * 0.08, ink)
		_:
			# Two people.
			for dx: float in [-0.18, 0.18]:
				draw_circle(c + Vector2(s * dx, -s * 0.16), s * 0.1, ink)
				draw_arc(c + Vector2(s * dx, s * 0.22), s * 0.18, PI, TAU, 12, ink, 2.0, true)


static func _roman(n: int) -> String:
	return ["", "I", "II", "III", "IV", "V", "VI"][clampi(n, 0, 6)] # NO_TRANSLATE
