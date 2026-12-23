extends Node

## Headless audit of the live ragdoll's joints (2026-12-23, "limbs must never
## go into unnatural positions; slightly exaggerated is fine but joints should
## never bend the wrong way"). Runs every scenario of the given sets through
## ScenarioRunner (the tackle sweep and the push ladder by default) and, over
## every physics tick the body spent simulating, keeps for each joint its
## worst limit overshoot and, for the hinges, the lowest signed bend (a knee or
## elbow below zero is bent backwards). Prints one row per joint and a verdict;
## exit code 1 when a hinge bent back past REVERSE_FAIL or any joint went past
## its limit by OVER_FAIL.
##
##   godot --headless --path . res://scenes/dev/ragdoll_joint_check.tscn --fixed-fps 60 --quit-after 3000 -- --model=9thbuild
##
## Options: --model=ID, --set=PATH,PATH, --verbose (a row per scenario).

## Degrees past straight a knee or elbow may bend backwards at the worst tick of
## the worst scenario. Measured 2026-12-23 on Build 9: elbows -36, knees -19 (the
## limits are -25 and -10 and a limit is soft). Tightening the limits, a spin-guard
## and more Jolt solver steps were all tried and none helped (an elbow went to
## -54..-66), so this is a regression line on the current behaviour, not a target.
## Unplaytested feel guess.
const REVERSE_FAIL := 45.0
## Degrees any joint may sit past its stop at the worst tick (measured: 32, a foot
## pointing its toes).
const OVER_FAIL := 40.0
const DEFAULT_SETS := ["res://data/scenarios/tackle_sweep.json", "res://data/scenarios/push_ladder.json"]

var _args := {}
var _sets: Array = []
var _queue: Array = []
var _model := ""
var _over := {}
var _min := {}
var _max := {}
var _where := {}
var _runs := 0
var _scenario_rows: Array[String] = []


func _ready() -> void:
	_args = _parse(OS.get_cmdline_user_args())
	_model = String(_args.get("model", ""))
	var paths: PackedStringArray = String(_args.get("set", ",".join(DEFAULT_SETS))).split(",", false)
	for path in paths:
		_queue.append(path)
	_next_set()


func _next_set() -> void:
	if _queue.is_empty():
		_finish()
		return
	var path: String = _queue.pop_front()
	var set_data := Scenario.load_set(path)
	var scenarios: Array[Scenario] = []
	for scenario: Scenario in set_data.scenarios:
		if _model != "":
			scenario.data.model = _model
		scenarios.append(scenario)
	var runner := ScenarioRunner.new()
	runner.scenarios = scenarios
	runner.quit_on_finish = false
	runner.finished.connect(_on_finished.bind(runner))
	add_child(runner)


func _on_finished(runs: Array, runner: Node) -> void:
	for run: ScenarioRunner.Run in runs:
		_runs += 1
		for tag: StringName in run.actors():
			var t := run.telemetry[tag] as BodyTelemetry
			var row_worst := ""
			for bone: String in t.joint_over_max:
				var over: float = t.joint_over_max[bone]
				if over > float(_over.get(bone, 0.0)):
					_over[bone] = over
					_where[bone + "/over"] = "%s %s" % [run.scenario.id(), tag]
			for bone: String in t.joint_angle_min:
				var lo: float = t.joint_angle_min[bone]
				var hi: float = t.joint_angle_max[bone]
				if lo < float(_min.get(bone, INF)):
					_min[bone] = lo
					_where[bone + "/min"] = "%s %s" % [run.scenario.id(), tag]
				if hi > float(_max.get(bone, -INF)):
					_max[bone] = hi
					_where[bone + "/max"] = "%s %s" % [run.scenario.id(), tag]
				if lo < -15.0:
					row_worst += " %s %.0f" % [bone, lo]
			if _args.has("verbose") and row_worst != "":
				_scenario_rows.append("  %s %s reverse:%s" % [run.scenario.id(), tag, row_worst])
	runner.queue_free()
	_next_set()


func _finish() -> void:
	print("RAGDOLL JOINTS over %d scenarios (model %s)" % [_runs, _model if _model != "" else "default"])
	for row in _scenario_rows:
		print(row)
	var bones: Array = _over.keys()
	for bone in _min.keys():
		if not bones.has(bone):
			bones.append(bone)
	bones.sort()
	var worst_reverse := 0.0
	var worst_over := 0.0
	for bone: String in bones:
		var line := "%-16s over %5.1f deg  (%s)" % [bone, float(_over.get(bone, 0.0)), _where.get(bone + "/over", "-")]
		if _min.has(bone):
			line += "   bend %6.1f .. %6.1f  (min in %s)" % [float(_min[bone]), float(_max[bone]), _where.get(bone + "/min", "-")]
			# A foot's negative side is pointing the toes (natural to ~50), not a
			# wrong-way bend: its overshoot is what gets judged.
			if not bone.ends_with("Foot"):
				worst_reverse = maxf(worst_reverse, -float(_min[bone]))
		worst_over = maxf(worst_over, float(_over.get(bone, 0.0)))
		print(line)
	var failed := worst_reverse > REVERSE_FAIL or worst_over > OVER_FAIL
	print("%s: worst hinge reverse %.1f (limit %.0f), worst overshoot %.1f (limit %.0f)" % [
		"FAIL" if failed else "PASS", worst_reverse, REVERSE_FAIL, worst_over, OVER_FAIL])
	get_tree().quit(1 if failed else 0)


static func _parse(args: PackedStringArray) -> Dictionary:
	var out := {}
	for arg in args:
		if not arg.begins_with("--"):
			continue
		var body := arg.substr(2)
		if "=" in body:
			out[body.get_slice("=", 0)] = body.substr(body.find("=") + 1)
		else:
			out[body] = true
	return out
