extends Node3D

## Dev check: when the AI carrier has the ball near goal, does he shoot, and if
## not, what stopped him. Runs an all-AI Full Game headless (ai_flow_check's
## setup) and catches the frame each possession's decision is made.
##
## --reach prints how far a full-charge kick carries at each difficulty's
## kick power (RosterGenerator.difficulty_squad()) and quits.
##
## --cases stages set situations (boundary side, closed down, after a mark) and
## prints what a carrier decides at each level, at that level's typical kick
## power; exit 1 if one isn't as expected. Only the decision, no physics.
##
## --difficulty=0..3 (EASY..ELITE) sets Settings.quick_difficulty and puts that
## draw on BOTH sides (HOME would otherwise play on the saved CharacterProfile),
## so one match gives twice the decisions.
##
##   Godot_console.exe --headless --path . res://scenes/dev/shot_choice_check.tscn --fixed-fps 60 -- --reach
##   Godot_console.exe --headless --path . res://scenes/dev/shot_choice_check.tscn --fixed-fps 60 -- --cases
##   Godot_console.exe --headless --path . res://scenes/dev/shot_choice_check.tscn --fixed-fps 60 -- --difficulty=3 --seconds=600 --seed=1
##
## One line per run, `SHOT_CHOICE ...`. AI v AI is not a human reading the
## play, so compare one build with another over several seeds.

const FULL_GAME := "res://scenes/modes/full_game.tscn"
## Decisions this far (m, straight line to the goal's centre) from goal count.
const IN_PLAY_RANGE := 55.0
const BANDS := [20.0, 30.0, 40.0, 50.0, 55.0]

var _seconds := 600.0
var _difficulty := 1
var _reach_only := false
var _cases_only := false
var _sim := 0.0
var _game: Node
var _decided := {}          # player -> true while this possession's call is logged
var _log: Array[Dictionary] = []
var _goals := 0
var _behinds := 0


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		match kv[0]:
			"seconds": _seconds = float(kv[1])
			"seed": seed(int(kv[1]))
			"difficulty": _difficulty = clampi(int(kv[1]), 0, Settings.Difficulty.size() - 1)
			"reach": _reach_only = true
			"cases": _cases_only = true
	HighlightPrefs.transient = true
	# No full-match recording: it would overwrite the player's last match.replay.
	HighlightPrefs._ensure()
	HighlightPrefs._full_match = false
	GameState.career_active = false
	# The longest quarter, so full time never swaps this scene out mid-run.
	Settings.quarter_length_index = Tuning.QUARTER_LENGTH_OPTIONS.size() - 1
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	Settings.quick_difficulty = _difficulty as Settings.Difficulty
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	if human != null:
		var slot: int = (_game.get("_home_players") as Array).find(human)
		human.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
			_game.call("_kickoff_slot", slot, 1.0, Tuning.Team.HOME)))
		ControlMode.set_controlled_player(Tuning.Team.HOME, null)
	var squad := RosterGenerator.difficulty_squad(Settings.quick_away_name(), _difficulty)
	var home: Array = _game.get("_home_players")
	for i in mini(home.size(), squad.size()):
		var e := squad[i]
		_game.call("_apply_stats", home[i], float(e["speed"]), float(e["agility"]),
			float(e["kick_power"]), float(e["kick_accuracy"]), float(e["height"]), float(e["jump"]))
	(_game.get("_field") as Field).scored.connect(func(_t: Tuning.Team, goal: bool) -> void:
		if goal:
			_goals += 1
		else:
			_behinds += 1)


func _physics_process(delta: float) -> void:
	_sim += delta
	if _cases_only:
		if _sim > 0.5:
			set_physics_process(false)
			get_tree().quit(_run_cases())
		return
	if _reach_only:
		if _sim > 0.5:
			_report_reach()
			set_physics_process(false)
			get_tree().quit()
		return
	for p: PlayerController in PlayerRegistry.all():
		if not p.is_carrying():
			_decided.erase(p)
			continue
		var brain := p.brain() as AIBrain
		if brain == null or _decided.has(p):
			continue
		var call := ""
		if brain._shot_frames > 0:
			call = "shot"
		elif brain._call_frames > 0:
			call = "pass"
		elif brain._kick_committed:
			call = "snap"
		elif brain._handball_pressed:
			call = "handball"
		if call == "":
			continue
		_decided[p] = true
		_record(p, brain, call)
	if _sim >= _seconds:
		_report()
		set_physics_process(false)
		get_tree().quit()


func _record(p: PlayerController, brain: AIBrain, call: String) -> void:
	var pos := p.global_position
	var line := brain._goal_line_x()
	var straight := Vector2(line - pos.x, pos.z).length()
	if straight > IN_PLAY_RANGE:
		return
	_log.append({"call": call, "straight": straight, "down": absf(line - pos.x),
		"mouth": brain._shot_mouth_deg(pos),
		"opp": SpatialQuery.nearest_opponent_distance(p, pos),
		"reach": brain._shot_charge(p, pos) <= 1.0,
		"protected": p.is_protected(), "retreat": p.is_retreating_from_mark(),
		"marked": p.holds_set_shot_mark(Tuning.FIELD_LENGTH)})


func _report() -> void:
	var by_call := {}
	var bands := {}
	var wide := [0, 0]       # [decisions with |angle| wide, of which kicked at goal]
	var marked := [0, 0]     # [decisions under a mark's protection, of which shots]
	var why := {"range": 0, "reach": 0, "angle": 0, "pressure": 0, "other": 0}
	var walking := 0         # shots started while still walking back off a mark
	for d: Dictionary in _log:
		by_call[d.call] = int(by_call.get(d.call, 0)) + 1
		var at_goal: bool = d.call == "shot" or d.call == "snap"
		for b: float in BANDS:
			if float(d.straight) <= b:
				var row: Array = bands.get(b, [0, 0])
				row[0] += 1
				row[1] += 1 if at_goal else 0
				bands[b] = row
				break
		if float(d.mouth) < 7.0:
			wide[0] += 1
			wide[1] += 1 if at_goal else 0
		if d.protected:
			marked[0] += 1
			marked[1] += 1 if at_goal else 0
		if at_goal:
			walking += 1 if d.retreat else 0
			continue
		var limit: float = Tuning.AI_KICK_RANGE + Tuning.AI_SHOT_RANGE_EXTRA[_difficulty] \
			+ (Tuning.MARK_RETREAT_DISTANCE if d.marked else 0.0)
		if float(d.down) > limit:
			why.range += 1
		elif not d.reach:
			why.reach += 1
		elif float(d.mouth) < Tuning.AI_SHOT_MIN_MOUTH_DEG[_difficulty]:
			why.angle += 1
		elif float(d.opp) < AIBrain.flow_pressure_radius and not d.protected:
			why.pressure += 1
		else:
			why.other += 1
	var shots := int(by_call.get("shot", 0)) + int(by_call.get("snap", 0))
	var out := "SHOT_CHOICE difficulty=%s seconds=%d decisions=%d at_goal=%d (%.0f%%) %s" % [
		Settings.DIFFICULTY_NAMES[_difficulty], int(_seconds), _log.size(), shots,
		100.0 * shots / maxf(_log.size(), 1.0), str(by_call)]
	var band_line := ""
	for b: float in BANDS:
		var row: Array = bands.get(b, [0, 0])
		band_line += " <=%.0fm %d/%d" % [b, row[1], row[0]]
	out += "  bands%s  tight_angle %d/%d  after_mark %d/%d  not_shot_because %s  goals=%d behinds=%d" % [
		band_line, wide[1], wide[0], marked[1], marked[0], str(why), _goals, _behinds]
	out += "  shots_while_walking_back=%d" % walking
	print(out)


func _report_reach() -> void:
	var p := (_game.get("_away_players") as Array)[0] as PlayerController
	for d in Settings.Difficulty.size():
		var reaches: Array[float] = []
		var powers: Array[float] = []
		for e: Dictionary in RosterGenerator.difficulty_squad(Settings.quick_away_name(), d):
			powers.append(float(e["kick_power"]))
			reaches.append(_reach(p, float(e["kick_power"])))
		reaches.sort()
		powers.sort()
		var at_40 := reaches.filter(func(r: float) -> bool: return r >= 41.0).size()
		var at_50 := reaches.filter(func(r: float) -> bool: return r >= 51.0).size()
		print("SHOT_CHOICE reach %-6s power %.2f..%.2f  full kick %.0f..%.0f m (median %.0f)  make 40 m: %d/18  make 50 m: %d/18" % [
			Settings.DIFFICULTY_NAMES[d], powers[0], powers[-1], reaches[0], reaches[-1],
			reaches[reaches.size() / 2], at_40, at_50])


## Flat distance a full-charge standing kick carries at `power`.
func _reach(p: PlayerController, power: float) -> float:
	p.kick_power_scale = power
	var params := p._kick_parameters(1.0, false)
	var points: PackedVector3Array = p._kick_trajectory._simulate(params.origin, params.launch_velocity)
	var landing := points[points.size() - 1]
	return Vector2(landing.x - params.origin.x, landing.z - params.origin.z).length()


# ── --cases ─────────────────────────────────────────────────────────

## Typical kick power of each level's squad (the middle of --reach's range).
const CASE_POWER := [0.9, 1.0, 1.1, 1.2]
## (EASY's leg can't make the 42 m wide one; a man at 2.9 m closes NORMAL down
## but not HARD.) name, m down the ground from the goal line, m off centre, opponent's distance
## (0 = none), mate [down, wide] (empty = none), under a mark's protection, and
## what each level is expected to do: S shot, N snap, P pass, - none of those.
const CASES := [
	["40 m in front", 40.0, 0.0, 0.0, [], false, "-SSS"],
	["50 m in front", 50.0, 0.0, 0.0, [], false, "---S"],
	["50 m, free mate 25 m out", 50.0, 0.0, 0.0, [25.0, 0.0], false, "PPPP"],
	["boundary, nobody central", 15.0, 35.0, 0.0, [], false, "--SS"],
	["boundary, free mate central", 15.0, 35.0, 0.0, [20.0, 2.0], false, "PPPP"],
	["wide but open view, mate central", 30.0, 30.0, 0.0, [20.0, 2.0], false, "PSSS"],
	["closed at 22 m, mate no better", 22.0, 0.0, 2.9, [35.0, 15.0], false, "PNSS"],
	["closed at 30 m, mate better placed", 30.0, 10.0, 2.0, [12.0, 0.0], false, "PPPP"],
	["just marked, man beside him", 35.0, 0.0, 1.5, [40.0, 20.0], true, "SSSS"],
]
## No kick can start yet, so he decides nothing. [name, what holds him up,
## m down from the goal line, mate (empty = none)].
const HELD_CASES := [
	["walking back off a mark, to shoot", "walk", 30.0, []],
	["walking back off a mark, to pass", "walk", 70.0, [40.0, 0.0]],
	["still taking the catch, to pass", "catch", 70.0, [40.0, 0.0]],
]


func _run_cases() -> int:
	var home: Array = _game.get("_home_players")
	var away: Array = _game.get("_away_players")
	var kicker := home[0] as PlayerController
	var opponent := away[0] as PlayerController
	var mate := home[1] as PlayerController
	var line := Tuning.FIELD_HALF_LENGTH - Field.GOAL_LINE_INSET
	var failures := 0
	for c: Array in CASES:
		var got := ""
		for level in Settings.Difficulty.size():
			# Everyone else far up the other end, out of every decision.
			for i in home.size():
				(home[i] as PlayerController).global_position = Vector3(-70.0, 0.0, i * 4.0 - 36.0)
				(away[i] as PlayerController).global_position = Vector3(-62.0, 0.0, i * 4.0 - 36.0)
			kicker.global_position = Vector3(line - float(c[1]), 0.0, float(c[2]))
			kicker.velocity = Vector3.ZERO
			kicker.kick_power_scale = CASE_POWER[level]
			kicker.set("_protected_timer", 5.0 if c[5] else 0.0)
			if float(c[3]) > 0.0:
				opponent.global_position = kicker.global_position + Vector3(-float(c[3]), 0.0, 0.0)
			if not (c[4] as Array).is_empty():
				mate.global_position = Vector3(line - float(c[4][0]), 0.0, float(c[4][1]))
			var brain := AIBrain.new()
			brain.ball = _game.get("_ball") as Ball
			brain.attack_direction = 1.0
			brain.shot_level = level
			brain._think_carrying(kicker, 1.0 / 60.0, kicker.global_position)
			if brain._shot_frames > 0:
				got += "S"
			elif brain._call_frames > 0:
				got += "P"
			elif brain._kick_committed:
				got += "N"
			else:
				got += "-"
		var ok: bool = got == c[6]
		failures += 0 if ok else 1
		print("SHOT_CHOICE case %-34s EASY..ELITE %s  %s" % [c[0], got, "ok" if ok else "EXPECTED " + c[6]])
	for w: Array in HELD_CASES:
		var waits := ""
		for level in Settings.Difficulty.size():
			for i in home.size():
				(home[i] as PlayerController).global_position = Vector3(-70.0, 0.0, i * 4.0 - 36.0)
				(away[i] as PlayerController).global_position = Vector3(-62.0, 0.0, i * 4.0 - 36.0)
			kicker.global_position = Vector3(line - float(w[2]), 0.0, 0.0)
			kicker.velocity = Vector3.ZERO
			kicker.kick_power_scale = CASE_POWER[level]
			kicker.set("_protected_timer", 5.0)
			if not (w[3] as Array).is_empty():
				mate.global_position = Vector3(line - float(w[3][0]), 0.0, float(w[3][1]))
			if w[1] == "walk":
				kicker._begin_mark_retreat()
			else:
				kicker.set("_action", Tuning.Action.MARK_SAFE)
			var brain := AIBrain.new()
			brain.ball = _game.get("_ball") as Ball
			brain.attack_direction = 1.0
			brain.shot_level = level
			brain._think_carrying(kicker, 1.0 / 60.0, kicker.global_position)
			waits += "-" if brain._shot_frames == 0 and brain._call_frames == 0 \
				and not brain._kick_committed and not brain._handball_pressed else "K"
			kicker._end_mark_retreat()
			kicker.set("_action", Tuning.Action.NONE)
		failures += 0 if waits == "----" else 1
		print("SHOT_CHOICE case %-34s EASY..ELITE %s  %s" % [w[0], waits,
			"ok" if waits == "----" else "EXPECTED ----"])
	failures += _hold_case(kicker, line)
	failures += _swing_case(kicker)
	print("SHOT_CHOICE cases: %s" % ("all as expected" if failures == 0 else "%d failed" % failures))
	return 1 if failures > 0 else 0


## A kick already committed when he is stunned: the hold waits with the stance
## instead of running out under it, and is all still there afterwards.
func _hold_case(kicker: PlayerController, line: float) -> int:
	const CHARGE := 0.5
	var brain := AIBrain.new()
	brain.ball = _game.get("_ball") as Ball
	brain.attack_direction = 1.0
	brain._commit_kick(CHARGE, Vector3(line, 0.0, 0.0), 0.3)
	kicker.set("_stun_timer", 1.0)
	for i in 60:
		brain._think_carrying(kicker, 1.0 / 60.0, kicker.global_position)
	var waited: bool = brain._kick_committed and not brain._kick_execute_pressed
	kicker.set("_stun_timer", 0.0)
	var frames := 0
	while brain._kick_committed and frames < 120:
		brain._think_carrying(kicker, 1.0 / 60.0, kicker.global_position)
		frames += 1
	var hold := ceili(Tuning.KICK_CHARGE_TIME * CHARGE * 60.0)
	var ok := waited and frames >= hold and frames <= hold + 2
	print("SHOT_CHOICE case %-34s waited=%s then %d frames of a %d frame hold  %s" % [
		"a committed kick through a stun", waited, frames, hold, "ok" if ok else "EXPECTED the whole hold"])
	return 0 if ok else 1


## Through his own kick or handball he holds the line and pace he struck it on.
## Running at goal there put that pace into the ball and carried it past the man,
## which nothing that only counts decisions sees.
func _swing_case(kicker: PlayerController) -> int:
	var line_held := Vector3(0.0, 0.0, 1.0)
	var bad := 0
	for action: Tuning.Action in [Tuning.Action.KICK, Tuning.Action.HANDBALL]:
		var brain := AIBrain.new()
		brain.ball = _game.get("_ball") as Ball
		brain.attack_direction = 1.0
		brain._move_dir = line_held
		brain._gait = 0.3
		kicker.set("_action", action)
		brain._think_carrying(kicker, 1.0 / 60.0, kicker.global_position)
		if not brain._move_dir.is_equal_approx(line_held) or not is_equal_approx(brain._gait, 0.3):
			bad += 1
	kicker.set("_action", Tuning.Action.NONE)
	print("SHOT_CHOICE case %-34s %s" % ["holds his line through the swing",
		"ok" if bad == 0 else "EXPECTED the same line and pace"])
	return 0 if bad == 0 else 1
