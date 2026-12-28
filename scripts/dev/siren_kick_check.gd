extends Node3D

## Dev check: the kick after the siren (FullGame._after_siren_candidate). Playtest
## 2026-12-15: "the kick after a siren keeps coming up. this should ONLY appear if a
## player has taken a mark and within set shot range. if not the quarter/game ends
## there." Playtest 2026-12-28: "I took a mark before the siren, then it went. I went
## into the goal kick feature, but it didn't let me take the shot after the siren. I
## was about 30m out so within range." (The mark's 5 s of protection was spent by the
## time a shot had been lined up, and the siren kick wanted it still running.)
##
## The siren is what FullGame's own loop sees when the clock reaches zero while running,
## so each case sets the scene the way the game would have it and then zeroes the clock:
## a player holds the ball under protection (FullGame._award_possession_at, the shared
## tail of a free kick, a kick-in and an out on the full) and, for a mark, has the
## legal-mark latch a real mark sets in _finish_mark_catch (note_legal_mark). Then the
## loop is left to decide. Each case says what it must do:
##
##   kick   the siren kick starts: _after_siren_active(), the clock stopped, play on
##   ends   the quarter ends there and then (a break after Q1 to Q3, full time after Q4)
##
## and every "kick" case is then played on until the quarter ends, which it must do
## within RESOLVE_SECONDS whatever the kicker does (kicks, or runs the shot clock out), in
## the same way the "ends" cases end it: a break after Q1 to Q3, full time after Q4.
##
## Cases cover a mark either side of the range (Tuning.GOAL_KICK_MAX_RANGE, the same gate
## the goal-kick prompt uses), the other team's mark (attacks the other way), a mark
## whose 5 s of tackle protection has lapsed while the shot was lined up (still a kick:
## the mark is the entitlement, for Tuning.SET_SHOT_CLOCK), a mark whose shot clock has run
## out or whose taker has run on from it (ends), and the three things that used to start it
## wrongly: a free kick inside range, a protected kick-in, and a mark out of range. Two
## more ask the human's own route, Y (FullGame._request_goal_kick), which restarts the
## set-shot clock. Pass/fail is printed; exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/siren_kick_check.tscn --fixed-fps 60

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const HOME := Tuning.Team.HOME
const AWAY := Tuning.Team.AWAY

## Frames the loop is given to decide after the clock reaches zero.
const DECIDE_FRAMES := 3
## A quarter this far in is a fresh one: the reset has finished its centre bounce.
const FRESH_QUARTER := 100.0
## The longest a siren kick is played on for before the quarter must have ended: the
## shot clock (Tuning.SET_SHOT_CLOCK), a flight (AFTER_SIREN_MAX_FLIGHT) and the score pause.
const RESOLVE_SECONDS := 40.0

## [name, team, metres from the goal LINE he attacks, metres off the centre line,
##  took a mark, still protected, quarter, what must happen,
##  seconds since the mark (0), metres run on from the mark (0), pressed Y (false)]
const CASES := [
	["mark 30 m out, home",                 HOME, 30.0,  0.0, true,  true,  1, "kick"],
	["mark 30 m out, away",                 AWAY, 30.0,  8.0, true,  true,  2, "kick"],
	["mark 45 m out",                       HOME, 45.0,  0.0, true,  true,  1, "kick"],
	["mark in range in the last quarter",   HOME, 30.0,  0.0, true,  true,  4, "kick"],
	["mark just out of range",              HOME, 64.0,  0.0, true,  true,  1, "ends"],
	["mark out of range, away",             AWAY, 80.0,  0.0, true,  true,  3, "ends"],
	["mark 30 m, 6 s ago, protection spent", HOME, 30.0, 0.0, true,  false, 1, "kick", 6.0],
	["mark 30 m, 12 s ago, Q2",             AWAY, 30.0,  0.0, true,  false, 2, "kick", 12.0],
	["mark 30 m, 8 s ago, last quarter",    HOME, 30.0,  0.0, true,  false, 4, "kick", 8.0],
	["mark 30 m, still walking back",       HOME, 30.0,  0.0, true,  true,  3, "kick", 1.0, 6.0],
	["mark 30 m, shot clock spent (30 s)",  HOME, 30.0,  0.0, true,  false, 1, "ends", 30.0],
	["mark 30 m, ran 25 m on from it",      HOME, 30.0,  0.0, true,  false, 1, "ends", 8.0, 25.0],
	["mark 30 m, 25 s ago, then pressed Y", HOME, 30.0,  0.0, true,  false, 1, "kick", 25.0, 0.0, true],
	["mark 30 m, 25 s ago, last quarter, Y", AWAY, 30.0, 0.0, true,  false, 4, "kick", 25.0, 0.0, true],
	["free kick 25 m out (no mark)",        HOME, 25.0,  0.0, false, true,  1, "ends"],
	["protected kick-in (no mark)",         AWAY, 150.0, 0.0, false, true,  1, "ends"],
	["mark out of range, last quarter",     HOME, 90.0,  0.0, true,  true,  4, "ends"],
	["open play, ball loose",               HOME, 30.0,  0.0, false, false, 1, "ends"],
]

var _game: Node
var _ball: Ball
var _case := 0
var _frames := -1
var _resolving := -1.0   # seconds a "kick" case has been played on, or -1
var _shooter: PlayerController
var _failures := 0
var _shot_taken := false


func _ready() -> void:
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	_ball = _game.get("_ball") as Ball
	_strip_human()


## Every player on an AI brain: the match starts with a human on HOME's slot, who
## would stand there. Y cases hand one back (ControlMode) and this takes him off again.
func _strip_human() -> void:
	var human := ControlMode.controlled_player(HOME)
	if human != null:
		var slot: int = (_game.get("_home_players") as Array).find(human)
		human.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), HOME, 1.0,
			_game.call("_kickoff_home_position", slot, 1.0, HOME)))
		ControlMode.set_controlled_player(HOME, null)


func _physics_process(delta: float) -> void:
	if _case >= CASES.size():
		return
	if _resolving >= 0.0:
		_resolve(CASES[_case], delta)
		return
	if _frames < 0:
		# Between cases: wait for a live quarter, then stage the next.
		if GameState.phase != GameState.Phase.PLAY or MatchState.seconds_remaining < FRESH_QUARTER \
				or not MatchState.clock_running:
			return
		_stage(CASES[_case])
		_frames = 0
		return
	_frames += 1
	if _frames < DECIDE_FRAMES:
		return
	var ok := _judge(CASES[_case])
	if ok and CASES[_case][7] == "kick":
		_resolving = 0.0
		_shot_taken = false
		return
	_next()


func _next() -> void:
	_case += 1
	_frames = -1
	_resolving = -1.0
	if _case >= CASES.size():
		print("siren_kick_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
		get_tree().quit(1 if _failures > 0 else 0)
		return
	_reset()


## Everything as it is the instant before the clock lapses.
func _stage(c: Array) -> void:
	var team: Tuning.Team = c[1]
	var dir := 1.0 if team == HOME else -1.0
	var field := _game.get("_field") as Field
	var spot := Vector3(field.goal_line_x(int(dir)) - dir * float(c[2]), 0.0, float(c[3]))
	var squad: Array = _game.get("_home_players") if team == HOME else _game.get("_away_players")
	_shooter = _game.call("_nearest_player", squad, spot)
	MatchState.quarter = int(c[6])
	var age: float = c[8] if c.size() > 8 else 0.0
	var off: float = c[9] if c.size() > 9 else 0.0
	var pressed_y: bool = c.size() > 10 and bool(c[10])
	if c[4] or c[5]:
		_shooter.global_position = spot
		_shooter.velocity = Vector3.ZERO
		_shooter.face_toward(Vector3(field.goal_line_x(int(dir)), 0.0, 0.0))
		_game.call("_award_possession_at", spot, _shooter, false)
		if c[4]:
			# What a legal mark leaves on its taker (PlayerController._finish_mark_catch).
			_shooter.note_legal_mark()
		else:
			_shooter.set("_legal_mark_set_shot", false)
		if not c[5]:
			_shooter.set("_protected_timer", 0.0)
		# The mark was taken `age` seconds ago, and he has since run `off` metres on from it.
		_shooter.set("_legal_mark_age", age)
		if off > 0.0:
			_shooter.global_position = spot - Vector3(dir * off, 0.0, 0.0)
		if pressed_y:
			# The human's own route: Y on a mark in range (FullGame._request_goal_kick).
			ControlMode.set_controlled_player(team, _shooter)
			var asked: bool = _game.call("_request_goal_kick") if team == HOME else false
			if team == HOME and not asked:
				print("  note: Y was refused for %s" % c[0])
			if team == AWAY:
				_shooter.begin_set_shot_clock()   # the FullGame route only serves the HOME human
	else:
		_game.call("_drop_all_balls")
		_ball.reset_at(spot + Vector3.UP * 0.3)
	GameState.phase = GameState.Phase.PLAY
	MatchState.clock_running = true
	MatchState.seconds_remaining = 0.0   # the siren: the next _physics_process of the game decides


func _judge(c: Array) -> bool:
	var kick: bool = _game.call("_after_siren_active")
	var kicker: Variant = _game.get("_after_siren_kicker")
	var want_kick: bool = c[7] == "kick"
	var phase := GameState.phase
	var ok := false
	var what := ""
	if want_kick:
		ok = kick and kicker == _shooter and not MatchState.clock_running \
			and phase == GameState.Phase.PLAY
		what = "kick started" if ok else "no siren kick (phase %s, clock %s)" % [phase, MatchState.clock_running]
	else:
		var over := GameState.Phase.FINISHED if int(c[6]) >= Tuning.QUARTERS_PER_MATCH \
			else GameState.Phase.STOPPAGE
		ok = not kick and phase == over and not MatchState.clock_running
		what = ("quarter ended" if int(c[6]) < Tuning.QUARTERS_PER_MATCH else "match ended") if ok \
			else "%s (phase %s, clock %s)" % ["siren kick started" if kick else "no end", phase, MatchState.clock_running]
	if not ok:
		_failures += 1
	print("%s  %-40s %s" % ["PASS" if ok else "FAIL", c[0], what])
	return ok


## A "kick" case, played on: whatever the kicker does the quarter must end, and the
## kick must be allowed to happen (the shot clock is Tuning.SET_SHOT_CLOCK from the siren,
## and he is not tackled or held up meanwhile).
func _resolve(c: Array, delta: float) -> void:
	_resolving += delta
	var shooter := _shooter
	if is_instance_valid(shooter) and not shooter.is_carrying():
		_shot_taken = true
	var final_quarter := int(c[6]) >= Tuning.QUARTERS_PER_MATCH
	# The full-time pause hands over to the match-end screen, a scene change: never let it.
	if GameState.phase == GameState.Phase.FINISHED:
		_game.set("_pause_timer", 0.0)
		_game.set("_pause_callback", Callable())
	var over := GameState.Phase.FINISHED if final_quarter else GameState.Phase.STOPPAGE
	var active: bool = _game.call("_after_siren_active")
	var ended: bool = GameState.phase == over and not active and not MatchState.clock_running
	if not ended and _resolving < RESOLVE_SECONDS:
		return
	if not ended:
		_failures += 1
	print("%s  %-40s %s after %.1f s (%s)" % ["PASS" if ended else "FAIL", "  ... then the " \
		+ ("match" if final_quarter else "quarter") + " ends", "ended" if ended else "did not end",
		_resolving, "shot taken" if _shot_taken else "shot clock ran out"])
	_next()


## A fresh quarter, through the real centre bounce, so the next case starts from live play.
func _reset() -> void:
	# The match-end screen is a scene change: never let the full-time pause reach it.
	_game.set("_pause_timer", 0.0)
	_game.set("_pause_callback", Callable())
	_game.set("_after_siren_kicker", null)
	_game.set("_after_siren_kicked", false)
	_game.call("_end_goal_kick")
	_strip_human()
	MatchState.start_quarter(1)
	GameState.phase = GameState.Phase.CENTRE_BOUNCE
	_game.call("_prepare_centre_bounce")
