class_name CoachDrillLibrary
extends RefCounted
## The drills a week can be filled with, read from data/coach/drills.json so
## they can be tuned (or added to) without touching code. Loading validates
## every entry: a drill with a misspelt attribute would otherwise train nothing
## and look like a balance problem.

const PATH := "res://data/coach/drills.json"

## id -> {id, name, minutes, intensity, injury_per_hour, familiarity, targets}
var drills: Dictionary = {}
## One line per entry that was rejected; empty when the file is good.
var errors: PackedStringArray = []


static func load_default() -> CoachDrillLibrary:
	var library := CoachDrillLibrary.new()
	library.load_file(PATH)
	return library


func load_file(path: String) -> bool:
	drills.clear()
	errors.clear()
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary and parsed.get("drills") is Array):
		errors.append("%s: not a drill catalogue" % path)
		return false
	for entry: Variant in parsed["drills"]:
		_add(entry)
	return errors.is_empty()


func has(id: String) -> bool:
	return drills.has(id)


func drill(id: String) -> Dictionary:
	return drills.get(id, {})


func ids() -> Array:
	return drills.keys()


func _add(entry: Variant) -> void:
	if not (entry is Dictionary and entry.get("id") is String and entry.get("targets") is Dictionary):
		errors.append("entry without an id and targets: %s" % str(entry))
		return
	var id: String = entry["id"]
	if drills.has(id):
		errors.append("%s: listed twice" % id)
		return
	if int(entry.get("minutes", 0)) <= 0:
		errors.append("%s: no minutes" % id)
		return
	var targets := {}
	for attribute: String in entry["targets"]:
		var known := attribute in CoachTuning.LIVE_ATTRIBUTES \
			or attribute in CoachTuning.COACH_ONLY_ATTRIBUTES
		var weight := float(entry["targets"][attribute])
		if not known or weight <= 0.0:
			errors.append("%s: bad target %s" % [id, attribute])
			return
		targets[attribute] = weight
	drills[id] = {
		"id": id,
		"name": String(entry.get("name", id)),
		"minutes": int(entry["minutes"]),
		"intensity": clampf(float(entry.get("intensity", 0.5)), 0.0, 1.0),
		"injury_per_hour": maxf(float(entry.get("injury_per_hour", 0.0)), 0.0),
		"familiarity": maxf(float(entry.get("familiarity", 0.0)), 0.0),
		"targets": targets,
	}
