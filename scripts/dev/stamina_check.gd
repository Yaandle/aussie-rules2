extends Node3D

## Dev check: stamina (Tuning's "Stamina"). Two parts.
##
## With no arguments, the rules on one bare player: how long a full tank lasts
## flat out, that an empty one stops him sprinting, that the tank shrinks with
## sprinting and that endurance stretches both. Exit code 0 when all hold.
##
## `-- --match` plays an all-AI match and prints what stamina did to it: how
## much the players sprinted, how often they ran out, and the tank left at each
## break. Numbers to judge the tuning by, not pass or fail. It reports as it
## goes, because a match takes minutes; `--seconds=N` stops after N seconds of
## play, `--quarter=N` sets the quarter length and `--effort=0` plays without
## the AI's effort runs.
##
##   Godot_console.exe --headless --path . res://scenes/dev/stamina_check.tscn --fixed-fps 60 -- --match

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const PLAYER := "res://scenes/player/player.tscn"
const STEP := 1.0 / 60.0

var _match := false
var _game: Node
var _players: Array[PlayerController] = []
var _sim := 0.0
var _quarter := 1
var _said := 0.0
var _seconds := 0.0
var _quarter_length := Tuning.QUARTER_LENGTH
var _at_siren: Array[float] = [1.0, 1.0, 1.0]
var _play_ticks := 0
var _sprint_ticks := {}
var _wants_ticks := {}
var _winded_ticks := {}
var _spells := {}
var _was_winded := {}
var _lowest := {}
var _failures := 0


func _ready() -> void:
	_match = OS.get_cmdline_user_args().has("--match")
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() == 2 and kv[0] == "seconds":
			_seconds = float(kv[1])
		elif kv.size() == 2 and kv[0] == "effort":
			AIBrain.effort_runs = int(kv[1]) != 0
		elif kv.size() == 2 and kv[0] == "quarter":
			_quarter_length = float(kv[1])
	if not _match:
		set_physics_process(false)
		_check_rules()
		return
	seed(1)
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	MatchState.quarter_length = _quarter_length
	MatchState.seconds_remaining = _quarter_length
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	if human != null:
		var slot: int = (_game.get("_home_players") as Array).find(human)
		human.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
			_game.call("_kickoff_slot", slot, 1.0, Tuning.Team.HOME)))
		ControlMode.set_controlled_player(Tuning.Team.HOME, null)
	for p: PlayerController in _game.get("_home_players") + _game.get("_away_players"):
		_players.append(p)


func _physics_process(delta: float) -> void:
	_sim += delta
	if _sim >= _said and _play_ticks > 0:
		print("t=%.0f wall=%.0f quarter %d, %.0f s left, phase %d" % [_sim,
			Time.get_ticks_msec() / 1000.0, MatchState.quarter,
			MatchState.seconds_remaining, GameState.phase])
		_print_summary()
		_said += 30.0
	if _seconds > 0.0 and _sim >= _seconds:
		_report()
		return
	# The breaks refill everyone, so the tank is read while the clock runs.
	if MatchState.seconds_remaining > 0.5 and MatchState.quarter == _quarter:
		_at_siren = _tanks()
	if MatchState.quarter != _quarter or GameState.phase == GameState.Phase.FINISHED:
		_print_break(_quarter)
		_quarter = MatchState.quarter
		if GameState.phase == GameState.Phase.FINISHED:
			_report()
			return
	if _sim > _quarter_length * Tuning.QUARTERS_PER_MATCH * 3.0:
		print("stamina_check: the match never finished")
		get_tree().quit(1)
		return
	if GameState.phase != GameState.Phase.PLAY:
		return
	_play_ticks += 1
	for p in _players:
		var pace := Vector2(p.velocity.x, p.velocity.z).length() / p.speed_scale
		var winded: bool = p.get("winded") == true
		if pace > Tuning.JOG_SPEED + 0.1:
			_sprint_ticks[p] = int(_sprint_ticks.get(p, 0)) + 1
		var brain: Object = p.get("_brain")
		if brain != null and float(brain.call("gait")) > Tuning.GAIT_JOG + 0.02:
			_wants_ticks[p] = int(_wants_ticks.get(p, 0)) + 1
		if winded:
			_winded_ticks[p] = int(_winded_ticks.get(p, 0)) + 1
			if not _was_winded.get(p, false):
				_spells[p] = int(_spells.get(p, 0)) + 1
		_was_winded[p] = winded
		_lowest[p] = minf(float(_lowest.get(p, 1.0)), p.stamina)


## [average tank, average cap, smallest cap] right now.
func _tanks() -> Array[float]:
	var tank := 0.0
	var cap := 0.0
	var worst := 1.0
	for p in _players:
		var c: Variant = p.get("stamina_cap")
		var top := float(c) if c != null else 1.0
		tank += p.stamina
		cap += top
		worst = minf(worst, top)
	return [tank / _players.size(), cap / _players.size(), worst]


func _print_break(quarter: int) -> void:
	print("end of quarter %d: tank %.2f, most it can hold %.2f (worst player %.2f)" % [
		quarter, _at_siren[0], _at_siren[1], _at_siren[2]])


func _report() -> void:
	set_physics_process(false)
	print("final, after %.0f s:" % _sim)
	_print_summary()
	print("score: %s v %s" % [MatchState.scoreline(Tuning.Team.HOME),
		MatchState.scoreline(Tuning.Team.AWAY)])
	get_tree().quit(0)


func _print_summary() -> void:
	var shares := {"sprinting": _sprint_ticks, "wanting to sprint": _wants_ticks,
		"out of puff": _winded_ticks}
	for name: String in shares:
		var values: Array[float] = []
		for p in _players:
			values.append(100.0 * float((shares[name] as Dictionary).get(p, 0)) / _play_ticks)
		values.sort()
		print("%% of live play %s: median %.0f, most %.0f" % [
			name, values[values.size() / 2], values[-1]])
	var spells := 0
	var lowest := 0.0
	var emptied := 0
	for p in _players:
		spells += int(_spells.get(p, 0))
		lowest += float(_lowest.get(p, 1.0))
		if float(_lowest.get(p, 1.0)) <= 0.001:
			emptied += 1
	print("lowest tank, average %.2f; %d of %d players ran dry; %d spells out of puff" % [
		lowest / _players.size(), emptied, _players.size(), spells])


# ── The rules on one player ──────────────────────────────────────────

func _check_rules() -> void:
	var player := (load(PLAYER) as PackedScene).instantiate() as PlayerController
	var average := _empties_after(player, CoachTuning.DEFAULT_LEVEL)
	var fit := _empties_after(player, CoachTuning.LEVELS - 1.0)
	var unfit := _empties_after(player, 0.0)
	print("flat out until dry: unfit %.0f s, average %.0f s, fit %.0f s" % [unfit, average, fit])
	_expect("endurance stretches the sprint", unfit < average and average < fit)

	_empties_after(player, CoachTuning.DEFAULT_LEVEL)
	_expect("an empty tank leaves him out of puff", player.winded)
	_expect("out of puff, he can only jog",
		player.stamina_limited_gait(1.0) <= Tuning.GAIT_JOG)
	_expect("sprinting shrinks the tank", player.stamina_cap < 1.0)
	var rest := _run(player, 0.0, func() -> bool: return not player.winded)
	print("standing until he can sprint again: %.1f s" % rest)
	_expect("he gets his sprint back by standing", not player.winded and rest < 15.0)
	_expect("and then may sprint", is_equal_approx(player.stamina_limited_gait(1.0), 1.0))

	_empties_after(player, CoachTuning.DEFAULT_LEVEL)
	var jogged := _run(player, Tuning.JOG_SPEED, func() -> bool: return not player.winded)
	print("jogging until he can sprint again: %.1f s" % jogged)
	_expect("and by jogging, only slower", not player.winded and jogged > rest)

	# A whole match of hard running: the tank shrinks, but never past its floor.
	player.reset_stamina()
	for spell in 40:
		_run(player, Tuning.SPRINT_SPEED, func() -> bool: return player.winded)
		_run(player, 0.0, func() -> bool: return player.stamina >= player.stamina_cap - 0.001)
	print("after 40 flat-out spells the tank holds %.2f" % player.stamina_cap)
	_expect("the tank has a floor",
		is_equal_approx(player.stamina_cap, Tuning.STAMINA_CAP_FLOOR))
	var late := _run_from(player, Tuning.SPRINT_SPEED)
	print("late in the match he is dry after %.0f s" % late)
	_expect("so late on he sprints for less", late < average * 0.75)
	player.reset_stamina()
	_expect("a new match starts fresh",
		player.stamina == 1.0 and player.stamina_cap == 1.0 and not player.winded)

	player.free()
	if _failures == 0:
		print("stamina_check: all as expected")
	get_tree().quit(_failures)


func _expect(what: String, ok: bool) -> void:
	print("  %s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_failures += 1


func _empties_after(player: PlayerController, endurance: float) -> float:
	player.endurance = endurance
	player.reset_stamina()
	return _run_from(player, Tuning.SPRINT_SPEED)


func _run_from(player: PlayerController, pace: float) -> float:
	return _run(player, pace, func() -> bool: return player.winded)


## Seconds at `pace` until `done` says so.
func _run(player: PlayerController, pace: float, done: Callable) -> float:
	player.velocity = Vector3(pace, 0.0, 0.0)
	var seconds := 0.0
	while not done.call() and seconds < 600.0:
		player._update_stamina(STEP)
		seconds += STEP
	return seconds
