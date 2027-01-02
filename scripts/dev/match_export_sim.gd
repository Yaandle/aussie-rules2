extends Node3D

## Dev check: plays an all-AI Full Game headless with every quarter shortened and
## lets MatchRecorder export it, so match_export_selftest has a real file to read.
##
##   Godot_console.exe --headless --path . res://scenes/dev/match_export_sim.tscn --fixed-fps 60 -- --quarter=25 --seed=1
##
## --quarter=<s>  quarter length, default 25 s (the pregame cards go no lower than 2 min)
## --seed=<n>     the random seed
## --out=<dir>   export folder, default <project>/userdata/match_exports (user:// is a
##                junction to it; see MatchRecorder.export_dir for why not user:// itself)
## --pause        pauses the tree for a while mid quarter 1 (see below)
## --page         also writes the dashboard page with this match inside it
## --watch        --page, and opens it in the browser. Both play the match with
##                each club's style, as a game on screen would; --quarter=180 is
##                a three-minute quarter
##
## Prints `MATCH_EXPORT_FILE <absolute path>` and `MATCH_EXPORT_SIM ...` when the
## file has landed, then quits. With --pause the sim stops the whole tree for
## 200 frames in the middle of quarter 1 and compares the play time it counted
## itself (physics ticks that ran) with the recorded quarter's last frame: the
## two must agree, i.e. the paused stretch is not in the file's clock.

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const FULL_GAME_SCRIPT := preload("res://scripts/modes/full_game.gd")

var _quarter_length := 25.0
var _do_pause := false
var _do_page := false
var _do_watch := false
var _game: Node
var _play := {}               ## quarter -> physics seconds counted by this node
var _closed := {}
var _paused_frames := 0
var _pause_done := false
var _finished_at := -1.0
var _wall_start := 0.0


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		match kv[0]:
			"quarter": _quarter_length = float(kv[1])
			"seed": seed(int(kv[1]))
			"pause": _do_pause = true
			"page": _do_page = true
			"watch": _do_watch = true
			"out": MatchRecorder.export_dir = kv[1]
	if MatchRecorder.export_dir.begins_with("user://"):
		MatchRecorder.export_dir = ProjectSettings.globalize_path("res://").path_join("userdata/match_exports")
	process_mode = Node.PROCESS_MODE_ALWAYS   # keeps counting frames while the tree is paused
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	MatchRecorder.allow_headless = true
	if _do_page or _do_watch:
		FULL_GAME_SCRIPT.club_styles_in_headless = true
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	# This node never pauses (it runs the pause test); the match under it must.
	_game.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(_game)
	# The game read the pregame quarter length in _ready; replace it before the clock runs.
	MatchState.quarter_length = _quarter_length
	MatchState.seconds_remaining = _quarter_length
	# All AI: hand the human back to an AI brain, as kick_turnover_check does.
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	if human != null:
		var slot: int = (_game.get("_home_players") as Array).find(human)
		human.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
			_game.call("_kickoff_slot", slot, 1.0, Tuning.Team.HOME)))
		ControlMode.set_controlled_player(Tuning.Team.HOME, null)
	_game.connect(&"match_event", func(kind: StringName, info: Dictionary) -> void:
		if kind == &"quarter_end":
			_closed[int(info.quarter)] = true)
	MatchState.score_changed.connect(func(team: Tuning.Team) -> void:
		print("SCORE team=%d q%d remaining=%.1f play=%.1f %d.%d" % [team, MatchState.quarter,
			MatchState.seconds_remaining, float(_play.get(MatchState.quarter, 0.0)),
			MatchState.goals[team], MatchState.behinds[team]]))
	_wall_start = Time.get_ticks_msec() / 1000.0


func _physics_process(delta: float) -> void:
	if get_tree().paused:
		return
	var q := MatchState.quarter
	if _closed.has(q):
		return
	_play[q] = float(_play.get(q, 0.0)) + delta


func _process(_delta: float) -> void:
	if _do_pause and not _pause_done:
		if not get_tree().paused and MatchState.quarter == 1 and float(_play.get(1, 0.0)) > 10.0:
			get_tree().paused = true
		if get_tree().paused:
			_paused_frames += 1
			if _paused_frames >= 200:
				get_tree().paused = false
				_pause_done = true
	if GameState.phase == GameState.Phase.FINISHED and _finished_at < 0.0:
		_finished_at = Time.get_ticks_msec() / 1000.0
	if _finished_at >= 0.0:
		MatchRecorder.poll()
		if MatchRecorder.has_match() and not MatchRecorder.is_busy():
			_report()
	elif Time.get_ticks_msec() / 1000.0 - _wall_start > maxf(900.0, _quarter_length * 20.0):
		print("MATCH_EXPORT_SIM timed out")
		get_tree().quit(1)


func _report() -> void:
	set_process(false)
	var failures := 0
	if MatchRecorder.last_error != OK:
		print("MATCH_EXPORT_SIM write failed: %s" % error_string(MatchRecorder.last_error))
		failures += 1
	var path := MatchRecorder.absolute_path()
	print("MATCH_EXPORT_FILE %s" % path)
	if _do_page or _do_watch:
		var page := MatchRecorder.write_watch_page(path)
		print("MATCH_EXPORT_PAGE %s" % page)
		if page == "":
			failures += 1
		elif _do_watch:
			OS.shell_open(page)
	var data: Dictionary = MatchRecorder.last_data
	var quarters: Array = data.quarters
	var line := "MATCH_EXPORT_SIM quarters=%d" % quarters.size()
	for q: Dictionary in quarters:
		var frames: PackedFloat64Array = q.frames
		var stride := 4 + 2 * (data.meta.players as Array).size()
		var last_t := frames[frames.size() - stride]
		line += "  q%d frames=%d last_t=%.2f sim_play=%.2f" % [q.number, frames.size() / stride, last_t, float(_play.get(q.number, 0.0))]
		# The recorder's quarter runs from its first physics tick to the quarter's end.
		if absf(last_t - float(_play.get(q.number, 0.0))) > 0.5:
			print("MATCH_EXPORT_SIM FAIL: quarter %d clock drifted from play time" % q.number)
			failures += 1
	if _do_pause:
		line += "  paused_frames=%d" % _paused_frames
	# What the scoreboard says must be what the file's score events say.
	var score := {"home": [0, 0], "away": [0, 0]}
	for q: Dictionary in quarters:
		for e: Dictionary in q.events:
			if e.type == "score":
				score[e.team][0 if e.kind == "goal" else 1] += 1
	line += "  score H %d.%d A %d.%d (MatchState %d.%d / %d.%d)" % [
		score.home[0], score.home[1], score.away[0], score.away[1],
		MatchState.goals[Tuning.Team.HOME], MatchState.behinds[Tuning.Team.HOME],
		MatchState.goals[Tuning.Team.AWAY], MatchState.behinds[Tuning.Team.AWAY]]
	if score.home[0] != MatchState.goals[Tuning.Team.HOME] or score.home[1] != MatchState.behinds[Tuning.Team.HOME] \
			or score.away[0] != MatchState.goals[Tuning.Team.AWAY] or score.away[1] != MatchState.behinds[Tuning.Team.AWAY]:
		print("MATCH_EXPORT_SIM FAIL: score events differ from MatchState")
		failures += 1
	print(line)
	print("MATCH_EXPORT_SIM %s" % ("done" if failures == 0 else "FAILED"))
	get_tree().quit(1 if failures > 0 else 0)
