extends Node

## Headless check of the ragdoll get-ups (2026-12-23, "a player knocked on their
## back rolls over then gets up naturally, never clips up to their feet"). Runs
## the tackle sweep through ScenarioRunner and, for every body that went down
## and got up, prints which get-up clip was chosen (getup_roll for a back
## landing on Builds 8 and 9, getup_face_down on the front), the stun that clip
## sets and whether the body was down (so the clip started from the floor
## rather than from a standing pose). Exit code 1 when a downed body had no
## clip, or a back landing on a model with the roll did not use it.
##
##   godot --headless --path . res://scenes/dev/getup_check.tscn --fixed-fps 60 --quit-after 3000 -- --model=9thbuild
##
## Options: --model=ID, --set=PATH.

const ROLL_MODELS := ["8thbuild", "9thbuild", "10thbuild"]

var _model := ""
var _failures := 0
var _counts := {}
var _stun := {}


func _ready() -> void:
	var args := {}
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--") and "=" in arg:
			args[arg.substr(2).get_slice("=", 0)] = arg.substr(arg.find("=") + 1)
	_model = String(args.get("model", ""))
	var set_data := Scenario.load_set(String(args.get("set", "res://data/scenarios/tackle_sweep.json")))
	var scenarios: Array[Scenario] = []
	for scenario: Scenario in set_data.scenarios:
		if _model != "":
			scenario.data.model = _model
		scenarios.append(scenario)
	var runner := ScenarioRunner.new()
	runner.scenarios = scenarios
	runner.quit_on_finish = false
	runner.finished.connect(_on_finished)
	add_child(runner)


func _on_finished(runs: Array) -> void:
	for run: ScenarioRunner.Run in runs:
		for tag: StringName in run.actors():
			var t := run.telemetry[tag] as BodyTelemetry
			var landing: Dictionary = t.stats.get("landing", {})
			if landing.is_empty():
				continue
			var state := String(landing.get("state", ""))
			var down := bool(landing.get("down", false))
			var face_down := bool(landing.get("face_down", false))
			var key := "%s down=%s face_down=%s" % [state if state != "" else "(none)", down, face_down]
			_counts[key] = int(_counts.get(key, 0)) + 1
			_stun[key] = maxf(float(_stun.get(key, 0.0)), float(landing.get("stun", 0.0)))
			if down and state == "":
				_failures += 1
				print("FAIL no clip for a downed body: %s %s" % [run.scenario.id(), tag])
			if down and not face_down and ROLL_MODELS.has(_model) and state != "getup_roll":
				_failures += 1
				print("FAIL back landing without the roll: %s %s (%s)" % [run.scenario.id(), tag, state])
	var keys: Array = _counts.keys()
	keys.sort()
	print("GETUPS (model %s)" % _model)
	for key: String in keys:
		print("  %-52s x%-3d max stun %.2f s" % [key, _counts[key], _stun[key]])
	print("%s: %d failures" % ["FAIL" if _failures > 0 else "PASS", _failures])
	get_tree().quit(1 if _failures > 0 else 0)
