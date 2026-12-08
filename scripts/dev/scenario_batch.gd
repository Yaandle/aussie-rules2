extends Node

## Headless batch for the Body Lab's scenarios (docs/MOTOR_CONTROL_AUDIT.md,
## Phase 0): runs a set file's scenarios through ScenarioRunner, prints a row
## per scenario in tackle_sweep's own format and its SUMMARY line, and can write
## or check a baseline. It replaces the sweep as the regression check, and the
## sweep stays until this reproduces it row for row.
##
##   godot --headless --path . res://scenes/dev/scenario_batch.tscn --fixed-fps 60 --quit-after 900 -- --compare
##
## Options (after the `--`):
##   --set=PATH            a set file (default res://data/scenarios/tackle_sweep.json)
##   --only=id,id          run only these scenario ids
##   --model=ID            run every scenario as this model (6thbuild, 7thbuild, 8thbuild)
##   --hz=N                physics ticks per second (default 60; 240 is the reference run)
##   --write-baseline      store the result as docs/baselines/<set>_<model>.json
##   --compare             check the result against that file; exit code 1 on a FAIL or DRIFT
##   --baseline=PATH       a different baseline file for the two above
##   --out=PATH            also write the result (same shape as a baseline) here
##   --trace=DIR           one file per scenario with every telemetry channel
##   --quiet               no rows, only the verdict
##
## FAIL is a change in what happened (down / up, the outcome); DRIFT is a number
## past the set's "tolerance"; NOTE is information. The falls are chaotic but a
## run repeats, so a clean tree compares clean; a Jolt or tuning change that
## moves a fall by centimetres lands as DRIFT inside the tolerance or nothing.

var _args := {}
var _set := {}
var _scenarios: Array[Scenario] = []
var _runner: ScenarioRunner


func _ready() -> void:
	_args = _parse(OS.get_cmdline_user_args())
	var path: String = _args.get("set", "res://data/scenarios/tackle_sweep.json")
	_set = Scenario.load_set(path)
	var only: PackedStringArray = String(_args.get("only", "")).split(",", false)
	for scenario: Scenario in _set.scenarios:
		if not only.is_empty() and not scenario.id() in only:
			continue
		if _args.has("model"):
			scenario.data.model = String(_args.model)
		_scenarios.append(scenario)
	if _scenarios.is_empty():
		push_error("scenario_batch: nothing to run in %s" % path)
		get_tree().quit(2)
		return
	if _args.has("hz"):
		Engine.physics_ticks_per_second = int(_args.hz)
	_runner = ScenarioRunner.new()
	_runner.name = "Runner"
	_runner.scenarios = _scenarios
	_runner.quit_on_finish = false
	_runner.finished.connect(_on_finished)
	add_child(_runner)


func _on_finished(runs: Array) -> void:
	var model: String = _scenarios[0].model()
	var legacy := ScenarioReport.legacy_rows(runs)
	if not _args.has("quiet"):
		for row: String in legacy.rows:
			print(row)
		print("SUMMARY %s" % legacy.totals)
	var result := ScenarioReport.normalise(ScenarioReport.baseline(_set.name, model, runs))
	var base_path: String = _args.get("baseline",
		"res://docs/baselines/%s_%s.json" % [_set.name, model])
	var exit_code := 0

	if _args.has("out"):
		_report_write(String(_args.out), result)
	if _args.has("trace"):
		for run: ScenarioRunner.Run in runs:
			for tag: StringName in run.actors():
				var file := "%s/%s_%s.json" % [String(_args.trace), run.scenario.id(), tag]
				_report_write(file, (run.telemetry[tag] as BodyTelemetry).to_json())
	if _args.has("write-baseline"):
		_report_write(base_path, result)
	if _args.has("compare"):
		var stored := ScenarioReport.read_json(base_path)
		if stored.is_empty():
			print("COMPARE: no baseline at %s (run with --write-baseline first)" % base_path)
			exit_code = 2
		else:
			var differences := ScenarioReport.compare(stored, result, _set.tolerance)
			var failed := 0
			for line in differences:
				print(line)
				if not line.begins_with("NOTE"):
					failed += 1
			if failed == 0:
				print("COMPARE: %d scenarios match %s (%d notes)" % [_scenarios.size(), base_path,
					differences.size()])
			else:
				print("COMPARE: %d changes against %s" % [failed, base_path])
				exit_code = 1
	get_tree().quit(exit_code)


func _report_write(path: String, data: Dictionary) -> void:
	var error := ScenarioReport.write_json(path, data)
	if error == OK:
		print("wrote %s" % path)
	else:
		push_error("scenario_batch: couldn't write %s (error %d)" % [path, error])


## "--key=value" and bare "--flag" to a dictionary.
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
