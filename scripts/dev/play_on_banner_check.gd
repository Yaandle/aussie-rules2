extends Node3D

## Dev check: the umpire's "PLAY ON - <why>" banner (FullGame._on_player_marked).
## Playtest 2026-12-15: it came up "when I handball to teammate or get the ruck tap",
## saying NOT FROM A KICK. A take of something that was never kicked is not a mark and
## never was, so nobody needs telling; the banner stays for the takes that were a kick
## (UNDER 15 M, OFF THE GROUND, TOUCHED), where it explains a mark that was not paid.
##
## Two ends, each on the real code:
##   the ball   a handball flight's reason is Ball.REASON_NOT_A_KICK, a short kick's is
##              UNDER 15 M (Ball.mark_ineligible_reason)
##   the game   FullGame._on_player_marked, for the human's own player, flashes the banner
##              for a kick's reason and not for the handball's, and not for a legal mark
##
## Reads the scoreboard's own banner card. The HUD option that switches umpire calls off is
## turned on in memory for the run (never saved), so the check does not depend on how the
## player has set up their HUD. Pass/fail is printed; exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/play_on_banner_check.tscn --fixed-fps 60

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const BallScene := preload("res://scenes/ball/ball.tscn")

var _failures := 0


func _ready() -> void:
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	# In memory only: Settings.save() is never called here.
	var hud := Settings.get("_hud") as Dictionary
	var had_banner: Variant = hud.get(&"umpire_banner", null)
	hud[&"umpire_banner"] = 1

	var game: Node = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(game)
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	await get_tree().physics_frame

	# --- the ball's reasons
	ball.launch(Vector3.RIGHT, 8.0, Vector3.ZERO, null, false, false, true)
	_report("a handball flight is not from a kick",
		ball.mark_ineligible_reason() == Ball.REASON_NOT_A_KICK, ball.mark_ineligible_reason())
	ball.launch(Vector3.RIGHT, 8.0, Vector3.ZERO, null, true, false, false)
	_report("a kick still under 15 m says so",
		ball.mark_ineligible_reason() == "UNDER 15 M", ball.mark_ineligible_reason())

	# --- the banner, for the human's own player
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	var scoreboard: Scoreboard = game.get("_scoreboard") as Scoreboard
	var panel := scoreboard.get("_banner_panel") as Panel
	var label := scoreboard.get("_banner") as Label
	if human == null or not (human.brain() is HumanBrain):
		_report("the game has a human-controlled player", false, "none")
	else:
		for row: Array in [
			[Ball.REASON_NOT_A_KICK, false, false],
			["UNDER 15 M", false, true],
			["OFF THE GROUND", false, true],
			["TOUCHED", false, true],
			["UNDER 15 M", true, false],   # a legal mark: it is a mark, the stat, no banner
		]:
			panel.visible = false
			label.text = ""
			human.set("last_play_on_reason", row[0])
			game.call("_on_player_marked", Tuning.Action.MARK_SAFE, row[1], human)
			var shown := panel.visible
			var text := label.text
			var want: bool = row[2]
			var ok := shown == want and (text == "PLAY ON — %s" % row[0] if want else text == "")
			_report("%s%s" % [row[0], " (a legal mark)" if row[1] else ""], ok,
				"banner %s \"%s\"" % ["shown" if shown else "not shown", text])
	if had_banner == null:
		hud.erase(&"umpire_banner")
	else:
		hud[&"umpire_banner"] = had_banner
	print("play_on_banner_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _report(name: String, ok: bool, detail: String) -> void:
	if not ok:
		_failures += 1
	print("%s  %s  (%s)" % ["PASS" if ok else "FAIL", name, detail])
