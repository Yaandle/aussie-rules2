extends Node3D

## Dev check: who the human is handed at a stoppage, and when. Playtest 2026-12-28:
## "when I tackle a player and it is ball up it randomly switches player, I think it
## is pre-emptively switching to ruckman too soon, just make it wait a bit longer
## until the ruckman are actually in position."
##
## FULL TEAM control with AUTO SWITCH FULL, the human put on a rover who tackles on a
## wing (a field ball-up, FullGame._on_field_ball_up) or sends the ball out (a throw-in,
## _trigger_out_of_bounds). The ruckmen are 30 m or more from the stoppage when it is
## called; they are only put on the spot when the contest begins (_begin_ruck_contest),
## CENTRE_BOUNCE_DELAY / OUT_OF_BOUNDS_PAUSE_DURATION later. Each case says when the
## "ruck" hand-over (FullGame.human_switched) must NOT happen and when it must:
##
##   not at the whistle, nor at any moment before both ruckmen stand on the spot
##   at the contest start + Tuning.RUCK_HANDOVER_DELAY, onto HOME's ruckman, with both
##     ruckmen within 2 m of the spot, and before the ball is thrown up (so the human
##     has the ruckman for the tap)
##   a centre bounce is unchanged: everyone is on his slot at once, so it is at the call
##   AUTO SWITCH OFF: no hand-over at all
##
## Pass/fail is printed; exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/ruck_handover_check.tscn --fixed-fps 60

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const HOME := Tuning.Team.HOME

var _game: Node
var _failures := 0
var _frame := 0
var _switches: Array[Dictionary] = []


func _ready() -> void:
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.FULL_TEAM
	Settings.auto_switch = Settings.AutoSwitch.FULL
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	_game.connect(&"human_switched", func(reason: StringName, _from: Node, to: Node) -> void:
		_switches.append({"reason": reason, "to": to, "frame": _frame}))
	_run()


func _tick() -> void:
	await get_tree().physics_frame
	_frame += 1


func _run() -> void:
	# The opening centre bounce first, so the match is in play.
	while GameState.phase != GameState.Phase.PLAY and _frame < 3000:
		await _tick()
	for i in 30:
		await _tick()
	await _case("field ball-up", "ball_up", Settings.AutoSwitch.FULL)
	await _case("throw-in", "throw_in", Settings.AutoSwitch.FULL)
	await _case("centre bounce (unchanged: at the call)", "centre_bounce", Settings.AutoSwitch.FULL)
	await _case("field ball-up, AUTO SWITCH OFF", "ball_up", Settings.AutoSwitch.OFF)
	print("ruck_handover_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _case(label: String, kind: String, mode: Settings.AutoSwitch) -> void:
	Settings.auto_switch = mode
	var home: Array = _game.get("_home_players")
	var away: Array = _game.get("_away_players")
	var ruck: PlayerController = home[0]
	var rover: PlayerController = home[5]
	print("-- %s" % label)
	# A clean live play: the human on the rover, who has just made his tackle on the wing.
	_game.set("_pause_timer", 0.0)
	_game.set("_pause_callback", Callable())
	GameState.phase = GameState.Phase.PLAY
	MatchState.clock_running = true
	_game.call("_assign_human_to", rover, &"probe")
	var wing := Vector3(-35.0, 0.0, 45.0)
	rover.global_position = wing
	away[5].global_position = wing + Vector3(1.0, 0.0, 0.0)
	ruck.global_position = Vector3(30.0, 0.0, -20.0)
	away[0].global_position = Vector3(32.0, 0.0, -22.0)
	for i in 5:
		await _tick()
	_switches.clear()
	var spot := wing
	var wait := 0.0
	var started := _frame
	match kind:
		"ball_up":
			spot = (away[5] as Node3D).global_position   # the tackled man's spot
			_game.call("_on_field_ball_up", rover, away[5])
			wait = Tuning.CENTRE_BOUNCE_DELAY
		"throw_in":
			spot = _game.call("_throw_in_point", Vector3(-35.0, 0.0, Tuning.FIELD_HALF_WIDTH + 1.0))
			_game.call("_trigger_out_of_bounds", Vector3(-35.0, 0.0, Tuning.FIELD_HALF_WIDTH + 1.0))
			wait = Tuning.OUT_OF_BOUNDS_PAUSE_DURATION
		"centre_bounce":
			spot = Vector3.ZERO
			_game.call("_prepare_centre_bounce")
			wait = Tuning.CENTRE_BOUNCE_DELAY
	# Watch the stoppage through to the toss: every frame, who is controlled and where the ruckmen are.
	var early_switch := -1.0
	var hand: Dictionary = {}
	var thrown_frame := -1
	var placed: Dictionary = {}
	var frames := int((wait + 4.0) * 60.0)
	for i in frames:
		await _tick()
		# The frame the contest begins is the frame the ruckmen are put on the spot: the
		# first frame the HOME ruckman, who started 30 m or more away, is on it.
		if placed.is_empty() and ruck.global_position.distance_to(spot) < 2.0:
			placed = {"frame": _frame, "ruck_dist": ruck.global_position.distance_to(spot),
				"opp_dist": (away[0] as Node3D).global_position.distance_to(spot)}
		for sw in _switches:
			if sw.reason == &"ruck" and hand.is_empty():
				hand = sw.duplicate()
		if thrown_frame < 0 and not (_game.get("_ball") as Ball).is_held and GameState.phase == GameState.Phase.PLAY:
			thrown_frame = _frame
		if not hand.is_empty() and thrown_frame >= 0:
			break
	var at := float(int(hand.get("frame", started)) - started) / 60.0
	if mode == Settings.AutoSwitch.OFF:
		_report("no hand-over under AUTO SWITCH OFF", hand.is_empty(), "switched at %.2f s" % at)
		return
	_report("a hand-over to HOME's ruckman happened", not hand.is_empty() and hand.to == ruck,
		"none" if hand.is_empty() else "went to %s" % hand.to)
	if hand.is_empty():
		return
	if kind == "centre_bounce":
		_report("at the call (everyone is on his slot at once)", at <= 0.1, "%.2f s after it" % at)
		return
	_report("not at the whistle: waits for the contest (>= %.1f s)" % wait,
		at >= wait, "switched %.2f s after the whistle" % at)
	_report("the ruckmen were put on the spot first", not placed.is_empty() and placed.ruck_dist < 2.0 \
		and placed.opp_dist < 2.0, "none placed" if placed.is_empty() \
		else "HOME ruck %.1f m, AWAY ruck %.1f m from the spot" % [placed.ruck_dist, placed.opp_dist])
	var after_placed := float(int(hand.frame) - int(placed.get("frame", hand.frame))) / 60.0
	_report("a beat after they are placed (>= %.1f s)" % Tuning.RUCK_HANDOVER_DELAY,
		after_placed >= Tuning.RUCK_HANDOVER_DELAY - 0.03, "%.2f s after" % after_placed)
	_report("in time for the tap (before the ball is thrown up)", thrown_frame < 0 or int(hand.frame) < thrown_frame,
		"ball up at frame %d, switch at %d" % [thrown_frame, hand.frame])


func _report(label: String, ok: bool, detail: String) -> void:
	print("  %s %s%s" % ["PASS" if ok else "FAIL", label, "" if ok else "  (" + detail + ")"])
	if not ok:
		_failures += 1
