extends Node3D

## Dev check: the centre-square law at a centre bounce (Tuning.CENTRE_SQUARE_CLOSED,
## docs/RULES_REFERENCE.md section 3), headless. Playtest 2026-12-15: "the players
## start moving inside the square. only the midfielders should".
##
## An all-AI Full Game (goal_kick_check's setup) is played, and every --every
## seconds of live play a centre bounce is called the way the game calls one: the
## quarter's own (CENTRE_BOUNCE_DELAY) and, alternately, a goal's restart, which waits
## longer (GOAL_RESTART_BOUNCE_DELAY) and so gave the AI longer to wander in
## (FullGame._prepare_centre_bounce). Every physics frame
## GameState.centre_square_closed is true, every player who is not one of the four
## on-ballers a side (spawn index 0 to 3) is looked at, and one who is inside the
## 50 m square by more than TOLERANCE is a breach. It reports:
##   bounces    centre bounces seen (the flag rising)
##   closed     physics frames the square was closed
##   breaches   frames with a non-on-baller inside, how many players, and the deepest
##              (m inside the line)
##   mids       on-baller frames inside the square while it was closed: the check
##              sees the square (a check that never sees anybody inside proves nothing)
##   opened     non-on-baller frames inside it once the ball was up (information: with
##              the old AI, which stood on its slots, it is often 0 in a short run)
##   tosses     closures that ended in the throw-up (the flag falling)
## Pass = at least two bounces, no breach, every closure ended in a toss, and mids above
## zero. Exit code 1 on a failure.
##
## --hold=0 (AIBrain.centre_hold) and --police=0 (the game's police_centre_square) switch
## the two things that keep the others out, to show the old behaviour: with both off
## the flow's zone pull walked the half-backs and half-forwards into the square.
## --flow=0 is the old AI, which stood on its slot anyway.
##
##   Godot_console.exe --headless --path . res://scenes/dev/centre_square_check.tscn --fixed-fps 60 -- --seed=1
##   ... -- --hold=0 --police=0      (the breach, to see the check can see it)

const FULL_GAME := "res://scenes/modes/full_game.tscn"
## A stride past the line is not a breach: the wall puts a body back the next frame.
const TOLERANCE := 0.25
## The least a live-play gap between called bounces can be: the toss, then some play.
const MIN_BOUNCES := 2

var _bounces_wanted := 6
var _every := 6.0
var _delay := -1.0
var _max_seconds := 200.0
var _game: Node
var _police := true
var _sim := 0.0
var _since_bounce := 0.0
var _was_closed := false
var _bounces := 0
var _tosses := 0
var _closed_frames := 0
var _breach_frames := 0
var _breachers := {}
var _deepest := 0.0
var _mid_frames := 0
var _open_frames := 0
var _done := false


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"bounces": _bounces_wanted = int(kv[1])
			"every": _every = float(kv[1])
			"delay": _delay = float(kv[1])
			"seconds": _max_seconds = float(kv[1])
			"seed": seed(int(kv[1]))
			"hold": AIBrain.centre_hold = kv[1] != "0"
			"police": _police = kv[1] != "0"
			"flow": AIBrain.offball_flow = kv[1] != "0"
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	_game.set("police_centre_square", _police)
	add_child(_game)
	# All AI: the human's player gets an AI brain on his own slot.
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	if human != null:
		var slot: int = (_game.get("_home_players") as Array).find(human)
		human.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
			_game.call("_kickoff_home_position", slot, 1.0, Tuning.Team.HOME)))
		ControlMode.set_controlled_player(Tuning.Team.HOME, null)


func _physics_process(delta: float) -> void:
	if _done:
		return
	_sim += delta
	var closed := GameState.centre_square_closed
	if closed and not _was_closed:
		_bounces += 1
		_since_bounce = 0.0
	if _was_closed and not closed:
		_tosses += 1
	_was_closed = closed
	_sample(closed)
	_since_bounce += delta
	if _sim >= _max_seconds:
		_report()
		return
	if closed:
		return
	# Live play for a while, then call the next bounce, as a goal would.
	if GameState.phase == GameState.Phase.PLAY and _since_bounce >= _every \
			and _bounces < _bounces_wanted:
		# --delay= forces one wait; otherwise the quarter's and a goal's, in turn.
		var wait := _delay if _delay > 0.0 else (Tuning.GOAL_RESTART_BOUNCE_DELAY if _bounces % 2 == 1
			else Tuning.CENTRE_BOUNCE_DELAY)
		_game.call("_prepare_centre_bounce", wait)
		return
	if _bounces >= _bounces_wanted and _since_bounce >= _every:
		_report()


func _sample(closed: bool) -> void:
	var half := Tuning.CENTRE_SQUARE_SIZE * 0.5
	if closed:
		_closed_frames += 1
	for team_players: Array in [_game.get("_home_players"), _game.get("_away_players")]:
		for i in team_players.size():
			var player := team_players[i] as PlayerController
			if not is_instance_valid(player):
				continue
			var p := player.global_position
			var inside := minf(half - absf(p.x), half - absf(p.z))
			var on_baller := i < Tuning.CENTRE_SQUARE_ON_BALLERS
			if closed:
				if on_baller and inside > 0.0:
					_mid_frames += 1
				elif not on_baller and inside > TOLERANCE:
					_breach_frames += 1
					_breachers[player.get_instance_id()] = true
					_deepest = maxf(_deepest, inside)
			elif not on_baller and inside > 0.0:
				_open_frames += 1


func _report() -> void:
	_done = true
	var ok := _bounces >= MIN_BOUNCES and _breach_frames == 0 and _mid_frames > 0 \
		and _tosses == _bounces
	print("CENTRE_SQUARE bounces=%d tosses=%d closed=%d breaches=%d players=%d deepest=%.2f mids=%d opened=%d  hold=%s police=%s flow=%s" % [
		_bounces, _tosses, _closed_frames, _breach_frames, _breachers.size(), _deepest, _mid_frames,
		_open_frames, AIBrain.centre_hold, _police, AIBrain.offball_flow])
	print("centre_square_check: %s" % ("the square is closed to all but the on-ballers until the throw-up" if ok
		else "FAILED"))
	get_tree().quit(0 if ok else 1)
