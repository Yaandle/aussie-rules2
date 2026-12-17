class_name ScenarioReport
extends RefCounted

## Turns ScenarioRunner's runs into the things a person or a regression
## check reads (docs/MOTOR_CONTROL_AUDIT.md, Phase 0): the old tackle_sweep's
## row text and SUMMARY line (so the new path can be shown to reproduce it),
## a baseline dictionary for a JSON file, and a comparison of two of them.
##
## A baseline is {"set", "model", "summary", "scenarios": {id: Run.summary()}}.
## Falls are chaotic but a run repeats, so a comparison is exact on what
## happened (did it fall, who went down, the outcome) and within a tolerance
## on how much (spin, angles, distances). The tolerances come from the set's
## "tolerance" ({"angle" deg, "spin" fraction, "distance" m, "time" s}); a
## scenario that drifts past one is reported, and the batch tool's exit code is
## 1 if anything failed or drifted.

const DEFAULT_TOLERANCE := {"angle": 12.0, "spin": 0.35, "distance": 0.6, "time": 0.35, "small": 0.05}

## key -> how it's compared. exact: must match. note: reported, never fails.
## The rest are the tolerance names above.
const RULES := {
	"outcome": "exact", "kind": "exact", "down": "exact", "face_down": "note", "joint": "note",
	"b": "small", "drive": "distance",
	"along": "distance", "across": "distance", "get_up_t": "time",
	"start": "spin", "speed": "spin", "spin": "spin", "hip_back": "angle", "joint_over": "angle",
	"margin_min": "distance", "margin_neg_s": "time", "unsupported_s": "time", "reaction_s": "time",
	"lean_max": "angle", "hips_min": "distance", "slip_max": "distance", "feet_down_min": "exact",
}


# ── The old sweep's text ─────────────────────────────────────────────

## One line per scenario, in the old tackle_sweep's format and wording, and the
## totals its SUMMARY line printed.
static func legacy_rows(runs: Array) -> Dictionary:
	var totals := {}
	var rows: Array[String] = []
	for run: ScenarioRunner.Run in runs:
		var sc := run.scenario
		var carrier := sc.actor(&"carrier")
		var tackler := sc.actor(&"tackler")
		var line := "%-5s %s from %3.0f°" % [sc.event(), "running " if float(carrier.gait) > 0.0 else "standing",
			float(tackler.from)]
		if float(carrier.mass) > 0.0 or float(tackler.mass) > 0.0:
			line += " %.0f/%.0f kg" % [float(carrier.mass), float(tackler.mass)]
		var outcome := run.outcome()
		line += " -> %s (drive %+.1f, b %.2f)" % [outcome.get("outcome", "-"),
			float(outcome.get("drive", NAN)), float(outcome.get("b", NAN))]
		if sc.event() == &"poke":
			# Nobody makes a poke: the case's own name, and its carrier's pace.
			line = "%-5s %s" % [sc.event(), sc.id().trim_prefix("poke_")]
		for tag: StringName in [&"c", &"t"]:
			line += " | " + _describe(run, tag, totals)
		rows.append(line)
	return {"rows": rows, "totals": totals}


static func _describe(run: ScenarioRunner.Run, tag: StringName, totals: Dictionary) -> String:
	if not run.telemetry.has(tag):
		return "%s: no ragdoll" % tag
	var telemetry := run.telemetry[tag] as BodyTelemetry
	var stats: Dictionary = telemetry.stats
	var key := String(tag) + "."
	# Recovery steps, when there were any (Tuning.MUSCLE_STEPS).
	var steps := ""
	if stats.has("steps"):
		var s := telemetry.summary(maxi(run.hit_tick, 0), run.contact, run.direction)
		steps = " steps %d %.2fm" % [int(s.get("steps", 0)), float(s.get("stepped", 0.0))]
	if not stats.has("frames"):
		return "%s: no ragdoll%s" % [tag, steps]
	var landing: Dictionary = stats.get("landing", {})
	var moved := Vector3.ZERO
	if landing.has("hips"):
		moved = (landing.hips as Vector3) - run.contact
		moved.y = 0.0
	var line: Vector3 = run.direction
	var down: bool = landing.get("down", false)
	totals[key + "down"] = int(totals.get(key + "down", 0)) + (1 if down else 0)
	totals[key + "falls"] = int(totals.get(key + "falls", 0)) + 1
	for stat in ["start", "spin", "hip_back", "joint_over"]:
		totals[key + stat + "_worst"] = snappedf(maxf(float(totals.get(key + stat + "_worst", 0.0)),
			float(stats.get(stat, 0.0))), 0.1)
	return "%s: %s along %.1f across %.1f %s t %.2f start %.0f peak %.1f/%.0f hip_back %.0f joint %s +%.0f" % [
		tag, "DOWN" if down else "up  ", moved.dot(line), moved.dot(Vector3.UP.cross(line)),
		"fd" if landing.get("face_down", false) else "fu", float(landing.get("time", -1.0)),
		float(stats.get("start", 0.0)), float(stats.get("speed", 0.0)),
		float(stats.get("spin", 0.0)), float(stats.get("hip_back", 0.0)),
		stats.get("joint", "-"), float(stats.get("joint_over", 0.0))] + steps


# ── Baselines ────────────────────────────────────────────────────────

static func baseline(set_name: String, model: String, runs: Array) -> Dictionary:
	var scenarios := {}
	for run: ScenarioRunner.Run in runs:
		scenarios[run.scenario.id()] = run.summary()
	return {"set": set_name, "model": model, "godot": Engine.get_version_info().string,
		"summary": legacy_rows(runs).totals, "scenarios": scenarios}


static func write_json(path: String, data: Dictionary) -> Error:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path).get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(_clean(data), "\t", true))
	file.close()
	return OK


## What a file would hold: NaN and infinity (not JSON) become null, vectors
## and string names become plain values, and every number a float, so a fresh
## baseline compares with a stored one on equal terms.
static func normalise(data: Dictionary) -> Dictionary:
	var parsed: Variant = JSON.parse_string(JSON.stringify(_clean(data)))
	return parsed if parsed is Dictionary else {}


static func _clean(value: Variant) -> Variant:
	if value is Dictionary:
		var out := {}
		for key: Variant in value:
			out[String(key)] = _clean(value[key])
		return out
	if value is Array:
		var out := []
		for item: Variant in value:
			out.append(_clean(item))
		return out
	if value is float:
		return value if is_finite(value) else null
	if value is Vector3:
		return [_clean(value.x), _clean(value.y), _clean(value.z)]
	if value is StringName:
		return String(value)
	return value


static func read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


# ── Comparing ────────────────────────────────────────────────────────

## Differences between a stored baseline and a fresh one (both baseline
## dictionaries; `now` is JSON round-tripped by the caller so numbers have
## the same types). Each line starts FAIL (what happened changed), DRIFT
## (how much, past a tolerance) or NOTE. Empty means they match.
static func compare(base: Dictionary, now: Dictionary, tolerance := {}) -> Array[String]:
	var tol := DEFAULT_TOLERANCE.duplicate()
	tol.merge(tolerance, true)
	var out: Array[String] = []
	var was: Dictionary = base.get("scenarios", {})
	var is_now: Dictionary = now.get("scenarios", {})
	for id: String in was:
		if not is_now.has(id):
			out.append("FAIL %s: in the baseline, not run" % id)
			continue
		_compare_value(id, "", was[id], is_now[id], tol, out)
	for id: String in is_now:
		if not was.has(id):
			out.append("NOTE %s: new, not in the baseline" % id)
	var sum_was: Dictionary = base.get("summary", {})
	var sum_now: Dictionary = now.get("summary", {})
	for key: String in sum_was:
		var a: float = float(sum_was[key])
		var b: float = float(sum_now.get(key, NAN))
		if key.ends_with("down") or key.ends_with("falls"):
			if a != b:
				out.append("FAIL SUMMARY %s: %s -> %s" % [key, a, b])
		elif absf(a - b) > _allowed(key.get_slice(".", 1).replace("_worst", ""), a, tol):
			out.append("DRIFT SUMMARY %s: %s -> %s" % [key, a, b])
	return out


static func _compare_value(id: String, path: String, was: Variant, now: Variant, tol: Dictionary,
		out: Array[String]) -> void:
	if was is Dictionary:
		if not now is Dictionary:
			out.append("FAIL %s %s: %s -> %s" % [id, path, was, now])
			return
		for key: String in was:
			_compare_value(id, key if path == "" else path + "." + key, was[key], (now as Dictionary).get(key), tol, out)
		return
	var key := path.get_slice(".", path.count("."))
	var rule: String = RULES.get(key, "note")
	if was == now:
		return
	if was == null or now == null:
		out.append("%s %s %s: %s -> %s" % ["NOTE" if rule == "note" else "FAIL", id, path, was, now])
		return
	if rule == "exact":
		out.append("FAIL %s %s: %s -> %s" % [id, path, was, now])
	elif rule == "note":
		out.append("NOTE %s %s: %s -> %s" % [id, path, was, now])
	elif absf(float(was) - float(now)) > _allowed(rule, float(was), tol):
		out.append("DRIFT %s %s: %s -> %s" % [id, path, was, now])


## How far a number may move: `rule` is a tolerance name, or a key from RULES.
static func _allowed(rule: String, value: float, tol: Dictionary) -> float:
	var name: String = RULES.get(rule, rule)
	if name == "spin":
		return maxf(absf(value) * float(tol.spin), 5.0)
	return float(tol.get(name, tol.distance))
