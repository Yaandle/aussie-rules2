class_name Scenario
extends RefCounted

## One situation for the body to be put in, as data (docs/MOTOR_CONTROL_AUDIT.md,
## Phase 0). The Body Lab shows it, `scenario_batch.tscn` runs a list of them
## headless, and both go through ScenarioRunner, so a case looks the same
## wherever it's run and its numbers can be compared. Nothing here is code:
## a case is a dictionary in a JSON file under `data/scenarios/`.
##
## A set file is {"name", "model", "run_in", "watch", "tolerance", "scenarios":
## [...]}; a scenario inherits the set's model / run_in / watch and overrides
## any of them. The fields:
##
##   id, title  a stable key (baselines are keyed by it) and a label
##   event      lunge | sling | bump | bump_miss | poke
##   carrier    the body that takes the contact (the one carrying the ball):
##                bearing  deg, its run direction (0 = -Z)
##                gait     0 = standing, 1 = full sprint (Tuning.speed_for_gait)
##                mass     kg, 0 = Tuning.PLAYER_DEFAULT_MASS_KG
##                stamina  0-1 at the contact (the run-in's drain is reset)
##   tackler    the body that makes it (not used by poke):
##                from     deg, where it comes from relative to the carrier's
##                         run (0 = head-on, 90 = their right, 180 = behind)
##                gait, mass, stamina as above
##   poke       a push on the carrier with nobody there (event == poke):
##                bone     which body it lands on (a PhysicsRagdoll bone)
##                impulse  N·s
##                bearing  deg, where it comes from (0 = front, 90 = right)
##                tone     muscle tone it leaves them at, 0-1
##                fall     true: a whole-body fall; false: a knock on their feet
##   run_in     physics frames of running before the contact (mid-stride)
##   watch      frames watched after it (past the longest get-up)
##
## Numbers a person turns in the lab are listed in PARAMS, with the path into
## the dictionary, so the panel and a headless run read the same fields.

const EVENTS: Array[StringName] = [&"lunge", &"sling", &"bump", &"bump_miss", &"poke"]

const DEFAULTS := {
	"id": "",
	"title": "",
	"event": "lunge",
	"model": "6thbuild",
	"carrier": {"bearing": 0.0, "gait": 1.0, "mass": 0.0, "stamina": 1.0},
	"tackler": {"from": 0.0, "gait": 1.0, "mass": 0.0, "stamina": 1.0},
	"poke": {"bone": "Chest", "impulse": 260.0, "bearing": 0.0, "tone": 1.0, "fall": false},
	"run_in": 75,
	"watch": 300,
}

## What the lab's panel can turn: [path, caption, min, max, step, unit]. Only
## the rows that apply to the scenario's event are shown (`applies`).
const PARAMS := [
	["tackler.from", "FROM", 0.0, 360.0, 15.0, "bearing"],
	["carrier.gait", "CARRIER", 0.0, 1.0, 0.05, "gait"],
	["tackler.gait", "TACKLER", 0.0, 1.0, 0.05, "gait"],
	["carrier.mass", "CARRIER KG", 55.0, 110.0, 1.0, "kg"],
	["tackler.mass", "TACKLER KG", 55.0, 110.0, 1.0, "kg"],
	["carrier.stamina", "C STAMINA", 0.0, 1.0, 0.05, ""],
	["tackler.stamina", "T STAMINA", 0.0, 1.0, 0.05, ""],
	["poke.impulse", "PUSH N·S", 50.0, 700.0, 10.0, "N·s"],
	["poke.bearing", "PUSH FROM", 0.0, 360.0, 15.0, "bearing"],
	["poke.tone", "TONE", 0.0, 1.0, 0.05, ""],
]

var data := {}


func _init(from := {}) -> void:
	data = _merged(DEFAULTS, from)


func id() -> String:
	return String(data.id)


func event() -> StringName:
	return StringName(data.event)


func model() -> String:
	return String(data.model)


func run_in() -> int:
	return int(data.run_in)


func watch() -> int:
	return int(data.watch)


func actor(role: StringName) -> Dictionary:
	return data[String(role)]


## The value at a dotted path ("tackler.from").
func get_param(path: String) -> Variant:
	var parts := path.split(".")
	return (data[parts[0]] as Dictionary)[parts[1]]


func set_param(path: String, value: Variant) -> void:
	var parts := path.split(".")
	(data[parts[0]] as Dictionary)[parts[1]] = value


## Whether a PARAMS row means anything for this scenario's event.
func applies(path: String) -> bool:
	if event() == &"poke":
		return path.begins_with("poke.") or path in ["carrier.gait", "carrier.mass", "carrier.stamina"]
	if event() == &"bump_miss":
		return path in ["tackler.gait", "tackler.mass", "tackler.stamina"]
	return not path.begins_with("poke.")


func duplicate_scenario() -> Scenario:
	return Scenario.new(data.duplicate(true))


## A short human label: "lunge running 90° 100/80 kg".
func label() -> String:
	if String(data.title) != "":
		return String(data.title)
	var carrier := actor(&"carrier")
	var text := "%s %s" % [event(), "running" if float(carrier.gait) > 0.0 else "standing"]
	if event() == &"poke":
		return "poke %s %.0f N·s from %.0f°" % [data.poke.bone, float(data.poke.impulse), float(data.poke.bearing)]
	text += " from %.0f°" % float(actor(&"tackler").from)
	if float(carrier.mass) > 0.0 or float(actor(&"tackler").mass) > 0.0:
		text += " %.0f/%.0f kg" % [float(carrier.mass), float(actor(&"tackler").mass)]
	return text


## Reads a set file. Returns {"name", "model", "tolerance", "scenarios":
## Array[Scenario]}, or an empty "scenarios" and a pushed error if the file
## can't be read.
static func load_set(path: String) -> Dictionary:
	var out := {"name": path.get_file().get_basename(), "model": "6thbuild", "tolerance": {},
		"scenarios": [] as Array[Scenario]}
	if not FileAccess.file_exists(path):
		push_error("Scenario: no file at %s" % path)
		return out
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		push_error("Scenario: %s isn't a JSON object" % path)
		return out
	var set: Dictionary = parsed
	out.name = String(set.get("name", out.name))
	out.model = String(set.get("model", out.model))
	out.tolerance = set.get("tolerance", {})
	var inherited := {"model": out.model}
	for key in ["run_in", "watch"]:
		if set.has(key):
			inherited[key] = set[key]
	for entry: Variant in set.get("scenarios", []):
		(out.scenarios as Array[Scenario]).append(Scenario.new(_merged(inherited, entry as Dictionary)))
	return out


## `base` with `over` laid on top, one level of nested dictionaries deep
## (carrier / tackler / poke merge field by field).
static func _merged(base: Dictionary, over: Dictionary) -> Dictionary:
	var out := base.duplicate(true)
	for key: Variant in over:
		if out.get(key) is Dictionary and over[key] is Dictionary:
			for field: Variant in over[key]:
				(out[key] as Dictionary)[field] = over[key][field]
		else:
			out[key] = over[key]
	return out
