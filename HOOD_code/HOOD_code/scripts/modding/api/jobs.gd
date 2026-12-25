extends RefCounted

## `hood.jobs`: phone jobs are built from [member JobsCatalog.TEMPLATES]. The
## easy way to make one is to copy a game template and change it:
##
##   var t := hood.jobs.template(hood.jobs.ids()[0])   # a copy
##   t["title"] = "Night Delivery"
##   hood.jobs.add_template("mymod_night_delivery", t, mod.id)
##
## Every field is in scripts/jobs/jobs_catalog.gd.

var hood
## mod id -> [template ids] ([method forget_mod]).
var by_mod: Dictionary = {}


func _init(api: Variant) -> void:
	hood = api


func ids() -> Array:
	return JobsCatalog.TEMPLATES.keys()


## A deep copy of a template, safe to edit ({} when there is none).
func template(id: StringName) -> Dictionary:
	return (JobsCatalog.TEMPLATES.get(id, {}) as Dictionary).duplicate(true)


func add_template(id: String, template_data: Dictionary, mod_id: String = "") -> bool:
	if id == "" or template_data.is_empty():
		hood.log_error("jobs.add_template: needs an id and a template", mod_id)
		return false
	JobsCatalog.TEMPLATES[StringName(id)] = template_data
	(by_mod.get_or_add(mod_id, []) as Array).append(StringName(id))
	hood.log_info("job template " + id, mod_id)
	return true


func remove_template(id: StringName) -> void:
	JobsCatalog.TEMPLATES.erase(id)


## Takes out every template [param mod_id] added (tools and tests).
func forget_mod(mod_id: String) -> void:
	for id: StringName in by_mod.get(mod_id, []):
		JobsCatalog.TEMPLATES.erase(id)
	by_mod.erase(mod_id)
