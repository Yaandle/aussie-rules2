extends Node

## Two promises the learned positioning rests on (docs/DQL_PLAN.md):
##  1. the network's forward pass is right (a small net worked by hand);
##  2. a match where every off-ball player has the policy and always chooses
##     KEEP plays out exactly as one where nobody has it, every player and the
##     ball in the same place twice a second.
## The leading drill (dql_drill) must keep the second one too.
## The second is played by two headless copies of the game (dql_match), one
## after the other, so it takes a few minutes. Whether the game's network picks
## what the trainer's does is `dql_train.py check`.
##
##   Godot_console.exe --headless --path . res://scenes/dev/dql_check.tscn

const SECONDS := 20
const MATCH := "res://scenes/dev/dql_match.tscn"
const DRILL := "res://scenes/dev/dql_drill.tscn"

var _failures := 0


func _ready() -> void:
	_check_net()
	var none := _match(["--learn=none"])
	var keep := _match(["--learn=both", "--force=0"])
	_expect(not none.is_empty() and not keep.is_empty(), "both matches reported")
	if not none.is_empty() and not keep.is_empty():
		_expect(int(keep.decisions) > 0, "the policy was asked (%d decisions)" % int(keep.decisions))
		_expect(int(none.decisions) == 0, "nobody had it in the other match")
		_expect(none.hash == keep.hash, "KEEP plays the same match (%s, %s)" % [none.hash, keep.hash])
	var lead := _match(["--learn=both", "--force=0", "--mode=lead"])
	_expect(not lead.is_empty() and int(lead.decisions) > 0, "leading mode asks (%d decisions)" % int(lead.get("decisions", 0)))
	if not none.is_empty() and not lead.is_empty():
		_expect(none.hash == lead.hash, "KEEP plays the same match there too (%s)" % lead.hash)
		_expect(int(lead.decisions) < int(keep.decisions), "and less often than for every run")
	var drill := _match(["--learn=none", "--reps=5"], DRILL)
	var drilled := _match(["--learn=home", "--force=0", "--reps=5"], DRILL)
	_expect(not drill.is_empty() and not drilled.is_empty(), "both drills reported")
	if not drill.is_empty() and not drilled.is_empty():
		_expect(int(drilled.decisions) > 0, "the drill's forwards were asked (%d decisions)" % int(drilled.decisions))
		_expect(drill.hash == drilled.hash, "KEEP plays the same drill (%s, %s)" % [drill.hash, drilled.hash])
		_expect(float(drill.teams[0].targeted) > 0.5, "and most reps end in a kick (%s a rep)" % drill.teams[0].targeted)
	print("dql_check: all as expected" if _failures == 0 else "dql_check: %d failed" % _failures)
	get_tree().quit(1 if _failures > 0 else 0)


func _expect(ok: bool, what: String) -> void:
	print("%s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_failures += 1


func _check_net() -> void:
	# x = (1, 2). Hidden: (1*1 + 0*2 + 0.5, -1*1 - 1*2 + 0) = (1.5, -3) -> ReLU (1.5, 0).
	# Out: (2*1.5 + 1*0 - 1, -1*1.5 + 0 + 0) = (2, -1.5), no ReLU on the last layer.
	var net := DqlNet.from_data({"layers": [
		{"in": 2, "out": 2, "w": [1, 0, -1, -1], "b": [0.5, 0]},
		{"in": 2, "out": 2, "w": [2, 1, -1, 0], "b": [-1, 0]}]})
	_expect(net != null and net.forward(PackedFloat32Array([1, 2])) == PackedFloat32Array([2.0, -1.5]),
		"forward pass")
	_expect(DqlNet.from_data({"layers": [{"in": 2, "out": 2, "w": [1], "b": [0, 0]}]}) == null,
		"a layer of the wrong shape is refused")


func _match(extra: Array, scene := MATCH) -> Dictionary:
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		scene, "--fixed-fps", "60", "--", "--seed=1",
		"--seconds=%d" % SECONDS]
	args.append_array(extra)
	var output: Array = []
	OS.execute(OS.get_executable_path(), args, output, true)
	for line: String in "\n".join(output).split("\n"):
		if line.begins_with("DQL_MATCH "):
			return JSON.parse_string(line.trim_prefix("DQL_MATCH "))
	return {}
