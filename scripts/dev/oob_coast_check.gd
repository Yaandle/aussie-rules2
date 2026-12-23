extends Node3D

## Dev check: the ball keeps travelling after it crosses the boundary
## (Tuning.OUT_OF_BOUNDS_BALL_COASTS; playtest 2026-12-23, "the ball still won't roll
## out of bounds, it just freezes"). A real Full Game: a ground ball is sent over
## the sideline; the out-of-bounds call must still come at once (phase STOPPAGE,
## "OUT OF BOUNDS"), the ball must go on moving and travel further out for a while
## under its own physics, nobody may gather it meanwhile, and once the pause ends
## the throw-in puts it back inside.
##
##   Godot_console.exe --headless --path . res://scenes/dev/oob_coast_check.tscn --fixed-fps 60

const FULL_GAME := "res://scenes/modes/full_game.tscn"

var _failures := 0


func _ready() -> void:
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	var game: Node = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(game)
	var waited := 0
	while GameState.phase != GameState.Phase.PLAY and waited < 3000:
		await get_tree().physics_frame   # the centre bounce, then open play
		waited += 1
	_report("open play is reached", GameState.phase == GameState.Phase.PLAY, "phase %s after %d frames" % [GameState.phase, waited])
	var ball: Ball = game.get("_ball") as Ball
	ball.global_position = Vector3(0.0, 1.0, 0.0)
	# Park the ball just inside the south boundary, clear of players, and roll it out.
	ball.reset_at(Vector3(0.0, Tuning.BALL_SEMI_MINOR, Tuning.FIELD_HALF_WIDTH * 0.96))
	for i in 3:
		await get_tree().physics_frame
	ball.linear_velocity = Vector3(0.0, 0.0, 16.0)   # a hard-hit ball: the grass takes a slow one inside a few metres
	var called := false
	var start_out := Vector3.ZERO
	for i in 120:
		await get_tree().physics_frame
		if GameState.phase == GameState.Phase.STOPPAGE and not called:
			called = true
			start_out = ball.global_position
			break
	_report("the out of bounds is called", called, "phase %s" % GameState.phase)
	print("    at call: pos %s vel %s" % [start_out, ball.linear_velocity])
	var after := start_out
	for i in 40:
		await get_tree().physics_frame
	after = ball.global_position
	var moved := Vector2(after.x - start_out.x, after.z - start_out.z).length()
	_report("the ball keeps moving after the call (%.2f m in 0.67 s)" % moved, moved > 0.5, "moved %.2f" % moved)
	_report("nobody can gather it while it is dead", ball.is_held, "is_held %s" % ball.is_held)
	for i in 400:
		await get_tree().physics_frame
		if GameState.phase != GameState.Phase.STOPPAGE:
			break
	var back := ball.global_position
	var inside := absf(back.z) < Tuning.FIELD_HALF_WIDTH
	_report("the restart puts it back inside the boundary", inside, "ball at %s" % back)
	print("oob_coast_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _report(label: String, ok: bool, detail: String) -> void:
	print("  %s %s%s" % ["PASS" if ok else "FAIL", label, "" if ok else "  (" + detail + ")"])
	if not ok:
		_failures += 1
