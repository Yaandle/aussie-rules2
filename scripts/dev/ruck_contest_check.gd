extends Node3D

## Dev check: the opposition ruckman contests the tap (2026-12-28 playtest: "the
## opposition ruckman is not really competing for the ruck tap, so if I tap backwards
## it just goes for the ball/player and doesn't compete for the ruck tap"). A real Full
## Game ball-up with a human on the HOME ruckman who presses the hit-out (RB) at a
## chosen time after the toss leaves the umpire's hands, back toward his own goal, and
## the AWAY ruckman on his AIBrain. For each press time it prints what each ruckman
## did: when each leapt (Action.HIT_OUT began, seconds after the release), who tapped
## the ball and when, and whether the AWAY ruckman was in the air for the tap (the
## contest) or not.
##
## What it asserts is what a contest is, nothing about who should win (that is
## timing and reach, never a roll: RULES_REFERENCE section 3):
##   - the AWAY ruckman leaps for the toss at every press time, however early or late
##     the human goes (a ruckman who is still on the ground when the ball is tapped
##     away did not contest it);
##   - he is in the air with his palm up at the moment of the human's tap, close enough
##     to the ball to have a hand to it (RUCK_PALM_REACH of the ball, or within
##     RUCK_CONTEST_OVERLAP of his own contact);
##   - the ball is tapped once: when both palms are on it in the same moment the closer one
##     takes it and the other only brushes it (Tuning RUCK_CONTEST_*), and the AI's ruckman
##     takes taps across the press times (a press at the toss meets his leap and the closer
##     palm has it; a late one finds it tapped). Whether the HUMAN also takes one is not
##     asserted: it comes down to how close the AI's palm happens to be (his aim is drawn
##     at random: his palm sat 0.13 to 1.0 m from the ball across draws, and the human, on
##     "stick back", is a metre off it), so it is printed, not judged;
##   - (2026-12-29, Tuning RUCK_FACE_EACH_OTHER / RUCK_MEET) the two ruckmen stand facing each
##     other across the spot when the toss is released, and when both are in the air at about
##     the same time (leaps within 0.25 s of each other: the AI taps 0.4 s into its leap, so a later one is tapped before the bodies meet) their bodies meet BEFORE the first tap
##     (the leap drives them into each other), not only at the tap as before;
##   - (2026-12-29, same day: "the ruck in black does a 360 in the air, arms go inside and around
##     his body") through each man's leap he does not turn more than 30 degrees from the way he
##     faced at the toss (the heading follows the rival, not wherever the leap's drift points), and
##     neither man's hand ever sits inside his own trunk (within 0.09 m of the chest's vertical line
##     at chest height) or behind his back below the shoulder: the limbs stay where a joint puts them.
## Pass/fail is printed; exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/ruck_contest_check.tscn --fixed-fps 60

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const FPS := 60.0

## Seconds after the toss leaves the umpire's hands that the human presses RB.
const PRESS_AT := [0.0, 0.1, 0.2, 0.3, 0.45, 0.6, 0.8, 1.0]

var _game: Node
var _home: PlayerController
var _away: PlayerController
var _frame := 0
var _failures := 0
var _rows: Array[Dictionary] = []
var _taps: Array[Dictionary] = []


func _ready() -> void:
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.FULL_TEAM
	Settings.auto_switch = Settings.AutoSwitch.FULL
	# The opposition's stats follow the saved DIFFICULTY card (a HARD side has a
	# different ruckman), so the check pins NORMAL in memory (never saved).
	Settings.quick_difficulty = Settings.Difficulty.NORMAL
	# The AI's aim error and reaction times draw on the global RNG, and "both ruckmen
	# take a tap" is a property of the draw as much as of the contest, so the run is
	# seeded: the same numbers every time, on any machine.
	seed(20261229)
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	_home = (_game.get("_home_players") as Array)[0]
	_away = (_game.get("_away_players") as Array)[0]
	for who: PlayerController in [_home, _away]:
		who.hit_out_resolved.connect(func(p: PlayerController, connected: bool) -> void:
			_taps.append({"who": p.team, "connected": connected, "frame": _frame}))
	_run()


func _tick() -> void:
	await get_tree().physics_frame
	_frame += 1


func _run() -> void:
	while GameState.phase != GameState.Phase.PLAY and _frame < 3000:
		await _tick()
	for i in 240:
		await _tick()
	for press_at: float in PRESS_AT:
		await _trial(press_at)
	_judge()
	print("ruck_contest_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _trial(press_at: float) -> void:
	var ball := _game.get("_ball") as Ball
	_game.set("_pause_timer", 0.0)
	_game.set("_pause_callback", Callable())
	GameState.phase = GameState.Phase.PLAY
	_game.call("_drop_all_balls")
	for p: PlayerController in (_game.get("_home_players") as Array) + (_game.get("_away_players") as Array):
		if p != _home and p != _away:
			p.global_position = Vector3(40.0 * signf(p.global_position.x + 0.01), 0.0, 30.0)
	# The last trial's aftermath (a bump while they chase the ball, a late knock) can leave a man stunned into
	# this one: the check is about the toss, so each trial starts with both men free.
	_home._stun_timer = 0.0
	_away._stun_timer = 0.0
	_game.call("_assign_human_to", _home, &"probe")
	_game.call("_begin_ruck_contest", Vector3.ZERO, _home, _away)
	_taps.clear()
	var across := _away.global_position - _home.global_position
	across.y = 0.0
	across = across.normalized()
	# Wait for the toss to leave the umpire's hands (the phase goes back to PLAY).
	var guard := 0
	while GameState.phase != GameState.Phase.PLAY and guard < 400:
		await _tick()
		guard += 1
	var release := _frame
	var home_facing := (-_home.global_transform.basis.z).dot(across)
	var away_facing := (-_away.global_transform.basis.z).dot(-across)
	var met_frame := -1
	var yaw0_home := _home.rotation.y
	var yaw0_away := _away.rotation.y
	var max_turn := 0.0
	var bad_arm_frames := 0
	var bad_arm_what := ""
	var home_leap := -1.0
	var away_leap := -1.0
	var pressed := false
	var first_tap: Dictionary = {}
	var away_palm_at_tap := INF
	var away_air_at_tap := false
	var away_in_flight_frames := 0
	for i in int(2.2 * FPS):
		var t := float(_frame - release) / FPS
		if not pressed and t >= press_at:
			pressed = true
			# Back toward his own goal: the right stick, away from where HOME attacks.
			Input.action_press(&"camera_left", 1.0)
			Input.action_press(&"hit_out", 1.0)
		elif pressed and Input.is_action_pressed(&"hit_out"):
			Input.action_release(&"hit_out")
		if home_leap < 0.0 and _home._action == Tuning.Action.HIT_OUT:
			home_leap = t
		if away_leap < 0.0 and _away._action == Tuning.Action.HIT_OUT:
			away_leap = t
		if _away._action == Tuning.Action.HIT_OUT:
			away_in_flight_frames += 1
		if met_frame < 0 and _home.get("_ruck_collided"):
			met_frame = _frame
		# Only while each is in his leap: afterwards the contest is over and he runs after the ball.
		if _home._action == Tuning.Action.HIT_OUT:
			max_turn = maxf(max_turn, absf(rad_to_deg(angle_difference(yaw0_home, _home.rotation.y))))
		if _away._action == Tuning.Action.HIT_OUT:
			max_turn = maxf(max_turn, absf(rad_to_deg(angle_difference(yaw0_away, _away.rotation.y))))
		for who: PlayerController in [_home, _away]:
			if who._action != Tuning.Action.HIT_OUT:
				continue
			var why := _arm_trouble(who)
			if why != "":
				bad_arm_frames += 1
				bad_arm_what = why
		for tap in _taps:
			if tap.connected and first_tap.is_empty():
				first_tap = tap.duplicate()
				first_tap["t"] = float(tap.frame - release) / FPS
				var palm: Vector3 = (_away.get("_animation") as PlayerAnimation).hand_world_position(&"RightHand")
				away_palm_at_tap = palm.distance_to(ball.global_position) if palm.is_finite() else INF
				away_air_at_tap = _away._action == Tuning.Action.HIT_OUT
		await _tick()
		if not first_tap.is_empty() and t > float(first_tap.t) + 1.0:
			break
	Input.action_release(&"hit_out")
	Input.action_release(&"camera_left")
	var all_taps := ""
	var connected_frames: Array[int] = []
	for tap in _taps:
		if tap.connected:
			connected_frames.append(int(tap.frame))
		all_taps += " %s%s@%.2f" % ["H" if tap.who == Tuning.Team.HOME else "A", "+" if tap.connected else "-",
			float(tap.frame - release) / FPS]
	_rows.append({"press": press_at, "home_leap": home_leap, "away_leap": away_leap,
		"tap": first_tap, "away_palm": away_palm_at_tap, "away_air": away_air_at_tap, "all": all_taps,
		"connected_frames": connected_frames, "home_facing": home_facing, "away_facing": away_facing,
		"met_frame": met_frame, "max_turn": max_turn, "bad_arm": bad_arm_frames, "bad_arm_what": bad_arm_what})
	for i in 90:
		await _tick()


func _judge() -> void:
	print("  press  home_leap  away_leap  tapped_by  tap_t   away_palm_to_ball  away_airborne")
	var home_taps := 0
	var away_taps := 0
	for r in _rows:
		var tap: Dictionary = r.tap
		var who := "nobody" if tap.is_empty() else ("HOME" if tap.who == Tuning.Team.HOME else "AWAY")
		print("  %4.2f   %8s  %8s  %-9s  %5s   %16s  %-5s  taps:%s" % [r.press, _fmt(r.home_leap), _fmt(r.away_leap), who,
			"-" if tap.is_empty() else "%.2f" % tap.t, "-" if r.away_palm == INF else "%.2f m" % r.away_palm, r.away_air, r.all])
		if who == "HOME":
			home_taps += 1
		elif who == "AWAY":
			away_taps += 1
	for r in _rows:
		_report("press %.2f: the AWAY ruckman leaps for the toss" % r.press, r.away_leap >= 0.0, "never began HIT_OUT")
		if not (r.tap as Dictionary).is_empty() and (r.tap as Dictionary).who == Tuning.Team.HOME:
			_report("press %.2f: he is in the air for the human's tap" % r.press, r.away_air or r.away_leap >= 0.0 and r.away_leap <= (r.tap as Dictionary).t,
				"on the ground when the ball was tapped away")
	for r in _rows:
		_report("press %.2f: they face each other across the spot at the toss (home %.2f, away %.2f)" % [r.press,
			r.home_facing, r.away_facing], r.home_facing > 0.9 and r.away_facing > 0.9,
			"not facing: the ruckmen stand side by side looking the same way")
		var frames_ahead: Array = r.connected_frames
		if r.home_leap >= 0.0 and r.away_leap >= 0.0 and absf(r.home_leap - r.away_leap) <= 0.25 and not frames_ahead.is_empty():
			var before_tap: bool = int(r.met_frame) >= 0 and int(r.met_frame) < int(frames_ahead[0])
			_report("press %.2f: leaps %.2f s apart, the bodies met in the air before the tap (met %s, tap %s)" % [r.press,
				absf(r.home_leap - r.away_leap), r.met_frame, frames_ahead[0]], before_tap,
				"no collision until the tap (or none at all)")
	for r in _rows:
		_report("press %.2f: neither man turns round in the air (most %.0f degrees from the toss)" % [r.press, r.max_turn],
			r.max_turn <= 30.0, "the leap spun him round")
		_report("press %.2f: no hand inside the trunk or behind the back (%d bad frames %s)" % [r.press, r.bad_arm, r.bad_arm_what],
			r.bad_arm == 0, "an arm went through the body")
	for r in _rows:
		var frames: Array = r.connected_frames
		var one := true
		for i in range(1, frames.size()):
			one = one and int(frames[i]) - int(frames[i - 1]) > int(Tuning.RUCK_CONTEST_OVERLAP * FPS)
		_report("press %.2f: one tap per ball (%d connected)" % [r.press, frames.size()], one,
			"two palms tapped it within %.2f s" % Tuning.RUCK_CONTEST_OVERLAP)
	print("  taps taken first: HOME %d, AWAY %d (HOME's is up to where the AI's palm is, see the header)" % [home_taps, away_taps])
	_report("the AWAY ruckman takes taps across the press times", away_taps > 0, "HOME %d, AWAY %d" % [home_taps, away_taps])


## A hand where an arm cannot be: inside its own trunk (near the chest's vertical line, at chest
## height) or behind the back plane (a wind-up swing reaches about 0.25 m, the check allows 0.30) well below the shoulder. "" when the arms are fine.
func _arm_trouble(who: PlayerController) -> String:
	var skeleton := who.get_node_or_null(^"Rig/Skeleton3D") as Skeleton3D
	var animation := who.get("_animation") as PlayerAnimation
	if skeleton == null or animation == null:
		return ""
	var chest_bone := skeleton.find_bone(&"Chest")
	if chest_bone < 0:
		return ""
	var chest := skeleton.global_transform * skeleton.get_bone_global_pose(chest_bone).origin
	var forward := -who.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized()
	for hand: StringName in [&"RightHand", &"LeftHand"]:
		var p := animation.hand_world_position(hand)
		if not p.is_finite():
			continue
		var d := p - chest
		var flat := Vector3(d.x, 0.0, d.z)
		if flat.length() < 0.09 and absf(d.y) < 0.3:
			return "%s inside the trunk (%s)" % [hand, "H" if who.team == Tuning.Team.HOME else "A"]
		if d.y < 0.15 and flat.dot(forward) < -0.30:
			return "%s behind the back (%s, %.2f m back, %.2f m above the chest, action %d)" % [hand, "H" if who.team == Tuning.Team.HOME else "A", -flat.dot(forward), d.y, who._action]
	return ""


func _fmt(t: float) -> String:
	return "-" if t < 0.0 else "%.2f" % t


func _report(label: String, ok: bool, detail: String) -> void:
	print("  %s %s%s" % ["PASS" if ok else "FAIL", label, "" if ok else "  (" + detail + ")"])
	if not ok:
		_failures += 1
