extends Node3D

## Dev check: the kick after the siren (FullGame._after_siren_candidate). Playtest
## 2026-12-15: "the kick after a siren keeps coming up. this should ONLY appear if a
## player has taken a mark and within set shot range. if not the quarter/game ends
## there."
##
## The siren is what FullGame's own loop sees when the clock reaches zero while running,
## so each case sets the scene the way the game would have it and then zeroes the clock:
## a player holds the ball under protection (FullGame._award_possession_at, the shared
## tail of a free kick, a kick-in and an out on the full) and, for a mark, has the
## legal-mark latch a real mark sets in _finish_mark_catch. Then the loop is left to
## decide. Each case says what it must do:
##
##   kick   the siren kick starts: _after_siren_active(), the clock stopped, play on
##   ends   the quarter ends there and then (a break after Q1 to Q3, full time after Q4)
##
## Cases cover a mark either side of the range (Tuning.GOAL_KICK_MAX_RANGE, the same gate
## the goal-kick prompt uses), the other team's mark (attacks the other way), a mark
## whose protection has lapsed, and the three things that used to start it wrongly: a free
## kick inside range, a protected kick-in, and a mark out of range. Pass/fail is printed;
## exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/siren_kick_check.tscn --fixed-fps 60

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const HOME := Tuning.Team.HOME
const AWAY := Tuning.Team.AWAY

## Frames the loop is given to decide after the clock reaches zero.
const DECIDE_FRAMES := 3
## A quarter this far in is a fresh one: the reset has finished its centre bounce.
const FRESH_QUARTER := 100.0

## [name, team, metres from the goal LINE he attacks, metres off the centre line,
##  took a mark, still protected, quarter, what must happen]
const CASES := [
	["mark 30 m out, home",                 HOME, 30.0,  0.0, true,  true,  1, "kick"],
	["mark 30 m out, away",                 AWAY, 30.0,  8.0, true,  true,  2, "kick"],
	["mark 45 m out",                       HOME, 45.0,  0.0, true,  true,  1, "kick"],
	["mark in range in the last quarter",   HOME, 30.0,  0.0, true,  true,  4, "kick"],
	["mark just out of range",              HOME, 64.0,  0.0, true,  true,  1, "ends"],
	["mark out of range, away",             AWAY, 80.0,  0.0, true,  true,  3, "ends"],
	["mark in range, protection lapsed",    HOME, 30.0,  0.0, true,  false, 1, "ends"],
	["free kick 25 m out (no mark)",        HOME, 25.0,  0.0, false, true,  1, "ends"],
	["protected kick-in (no mark)",         AWAY, 150.0, 0.0, false, true,  1, "ends"],
	["mark out of range, last quarter",     HOME, 90.0,  0.0, true,  true,  4, "ends"],
	["open play, ball loose",               HOME, 30.0,  0.0, false, false, 1, "ends"],
]

var _game: Node
var _ball: Ball
var _case := 0
var _frames := -1
var _shooter: PlayerController
var _failures := 0
var _settle := 0.0


func _ready() -> void:
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	_ball = _game.get("_ball") as Ball
	var human := ControlMode.controlled_player(HOME)
	if human != null:
		var slot: int = (_game.get("_home_players") as Array).find(human)
		human.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), HOME, 1.0,
			_game.call("_kickoff_home_position", slot, 1.0, HOME)))
		ControlMode.set_controlled_player(HOME, null)


func _physics_process(delta: float) -> void:
	if _case >= CASES.size():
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
	_judge(CASES[_case])
	_case += 1
	_frames = -1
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
	if c[4] or c[5]:
		_shooter.global_position = spot
		_shooter.velocity = Vector3.ZERO
		_shooter.face_toward(Vector3(field.goal_line_x(int(dir)), 0.0, 0.0))
		_game.call("_award_possession_at", spot, _shooter, false)
		# What a legal mark leaves on its taker (PlayerController._finish_mark_catch).
		_shooter.set("_legal_mark_set_shot", bool(c[4]))
		if not c[5]:
			_shooter.set("_protected_timer", 0.0)
	else:
		_game.call("_drop_all_balls")
		_ball.reset_at(spot + Vector3.UP * 0.3)
	GameState.phase = GameState.Phase.PLAY
	MatchState.clock_running = true
	MatchState.seconds_remaining = 0.0   # the siren: the next _physics_process of the game decides


func _judge(c: Array) -> void:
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
	print("%s  %-36s %s" % ["PASS" if ok else "FAIL", c[0], what])


## A fresh quarter, through the real centre bounce, so the next case starts from live play.
func _reset() -> void:
	# The match-end screen is a scene change: never let the full-time pause reach it.
	_game.set("_pause_timer", 0.0)
	_game.set("_pause_callback", Callable())
	_game.set("_after_siren_kicker", null)
	_game.set("_after_siren_kicked", false)
	MatchState.start_quarter(1)
	GameState.phase = GameState.Phase.CENTRE_BOUNCE
	_game.call("_prepare_centre_bounce")
