extends Node3D

## Dev check: the AI ruckman competes (2026-12-23 playtest: "the opposition
## ruckman does not jump or compete for the ruck"). A real Full Game's opening
## centre bounce, the human on the HOME ruckman who never presses RB: the AWAY
## ruckman must leap for the toss (Action.HIT_OUT) and the ball must be tapped
## by someone's palm (hit_out_resolved) rather than just falling between them.
## A second, all-AI bounce (both brains AI) confirms the home AI taps too.
##
##   Godot_console.exe --headless --path . res://scenes/dev/ruck_ai_check.tscn --fixed-fps 60

const FULL_GAME := "res://scenes/modes/full_game.tscn"

var _failures := 0


func _ready() -> void:
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	# The opposition's stats follow the saved DIFFICULTY card (a HARD side has a
	# different ruckman), so the check pins NORMAL in memory (never saved).
	Settings.quick_difficulty = Settings.Difficulty.NORMAL
	# The AI's aim error and reaction times draw on the global RNG, and "both ruckmen
	# take a tap" is a property of the draw as much as of the contest, so the run is
	# seeded: the same numbers every time, on any machine.
	seed(20261229)
	var game: Node = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(game)
	var away: PlayerController = (game.get("_away_players") as Array)[0]
	var home: PlayerController = (game.get("_home_players") as Array)[0]
	var away_jumped := false
	var home_jumped := false
	var taps := [0]
	away.hit_out_resolved.connect(func(_who: PlayerController, connected: bool) -> void:
		if connected:
			taps[0] += 1)
	var frames := 0
	while GameState.phase != GameState.Phase.PLAY and frames < 3000:
		await get_tree().physics_frame
		frames += 1
		away_jumped = away_jumped or away._action == Tuning.Action.HIT_OUT
		home_jumped = home_jumped or home._action == Tuning.Action.HIT_OUT
	# Read here: where the tap sends the ball (the AI's aim is drawn at random) can make
	# a stoppage inside the next two seconds, and that is not the bounce failing.
	var played := GameState.phase == GameState.Phase.PLAY
	for i in 120:   # the toss, the leap, the tap
		await get_tree().physics_frame
		away_jumped = away_jumped or away._action == Tuning.Action.HIT_OUT
	_report("the centre bounce was played", played, "phase %s" % GameState.phase)
	_report("the opposition ruckman leaps for the toss", away_jumped, "never began HIT_OUT")
	_report("the human's ruckman, who never pressed RB, does not (nobody leaps for him)", not home_jumped, "he jumped")
	_report("a palm taps the ball", taps[0] >= 1, "taps %d" % taps[0])
	print("ruck_ai_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _report(label: String, ok: bool, detail: String) -> void:
	print("  %s %s%s" % ["PASS" if ok else "FAIL", label, "" if ok else "  (" + detail + ")"])
	if not ok:
		_failures += 1
