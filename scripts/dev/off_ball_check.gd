extends Node3D

## Dev check: what players do when they don't have the ball, in an all-AI Full
## Game, headless (the same setup as ai_flow_check). docs/REAL_AFL_REFERENCE.md
## section 2 says what the real game shows: almost every off-ball player
## mid-stride and facing the play, a forward and his defender within 1-3 m of
## each other, two or three teammates within a few metres of the carrier, the
## team's shape following the ball up and down the ground. This measures the
## same things in AR2, so a change to AIBrain's off-ball movement has a before
## and after, and the playtest has numbers to be checked against.
##
## Sampled every physics frame, for every player who is not carrying, not
## ragdolled and not a ruck contestant, in four states of the game:
##   own    this player's team has the ball (a support player)
##   opp    the other team has it (a defender)
##   loose  nobody has it
##   stop   the umpire has it, or a ruck contest is live
## Per state: the share of samples standing (under 0.6 m/s), walking (to
## 2.5 m/s) and moving (faster), the mean speed, the share facing within 60
## degrees of the ball (`face`) and the same for the standing ones (`sface`),
## and the share with an opponent within 3 m / 6 m (`near3`, `near6`).
## Then, over the run: how many teammates are within 4, 8 and 12 m of a
## carrier (`sup4`, `sup8`, `sup12`), how closely each team's centre follows
## the ball along the ground (`shape_slope` and `shape_r`, a fit of the team's
## mean X on the ball's X, sampled once a second), the mean distance to the
## ball and the share within 15 m of it, and the match's box score with the
## ratios docs/REAL_AFL_REFERENCE.md section 3 compares (`hb_per_kick`,
## `marks_per_disp`, `tackles_per_kick`).
##
## AI v AI is not a human reading the play, so the numbers compare one build
## with another and don't predict a match. One run is a few hundred
## seconds: use several seeds for the box score (ai_flow_check says the same).
##
## The last two numbers are the wall time per physics frame (the whole sim, 36
## players, no renderer), for the cost of a change: compare runs made at the
## same load, not a run on a quiet machine with one on a busy one.
##
## Switches, all as `-- --name=value`: seconds, seed, flow (0/1:
## AIBrain.offball_flow, the off-ball movement of section 4), matchups (0/1:
## AIBrain.flow_matchups, man-on-man shadowing), gap / range / zpull / cpull / delay /
## hbfree / pressr (the flow's own numbers, AIBrain.flow_*), model (the player
## model, CharacterProfile.model_id, e.g. 9thbuild), contest (0/1:
## Tuning.TACKLE_CONTEST_ENABLED), tag (a label echoed in the line). One line
## out, `OFF_BALL ...`. It does not record the match for highlights.
##
##   Godot_console.exe --headless --path . res://scenes/dev/off_ball_check.tscn --fixed-fps 60 -- --seconds=300 --seed=1

const FULL_GAME := "res://scenes/modes/full_game.tscn"
## Under this a player is standing; under WALK_SPEED, walking.
const STAND_SPEED := 0.6
const WALK_SPEED := 2.5
const FACE_DEG := 60.0
const STATES := [&"own", &"opp", &"loose", &"stop"]

var _seconds := 300.0
var _tag := ""
var _game: Node
var _ball: Ball
var _sim := 0.0
var _acc := {}
## Teammates within 4 / 8 / 12 m of a carrier, summed over the frames one has.
var _sup := [0, 0, 0]
var _sup_frames := 0
var _dist_sum := 0.0
var _dist_n := 0
var _near15 := 0
## Once-a-second samples: [ball x, HOME mean x, AWAY mean x].
var _shape: Array = []
var _shape_t := 0.0
## Wall time between physics frames, microseconds, for the cost line.
var _last_usec := 0
var _frame_usec: PackedInt32Array = PackedInt32Array()


static func _blank() -> Dictionary:
	return {"n": 0, "stand": 0, "walk": 0, "move": 0, "speed": 0.0, "face": 0, "sface": 0,
		"stand_face_n": 0, "near3": 0, "near6": 0}


func _ready() -> void:
	var flow := true
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"seconds": _seconds = float(kv[1])
			"seed": seed(int(kv[1]))
			"flow": flow = kv[1] != "0"
			"matchups": AIBrain.flow_matchups = kv[1] != "0"
			"gap": AIBrain.flow_mark_gap = float(kv[1])
			"range": AIBrain.flow_man_range = float(kv[1])
			"zpull": AIBrain.flow_zone_pull = float(kv[1])
			"cpull": AIBrain.flow_carrier_pull = float(kv[1])
			"delay": AIBrain.flow_press_delay = float(kv[1])
			"hbfree": AIBrain.flow_handball_free = float(kv[1])
			"pressr": AIBrain.flow_pressure_radius = float(kv[1])
			"tag": _tag = kv[1]
			"contest": Tuning.TACKLE_CONTEST_ENABLED = kv[1] != "0"
			# Which player model every player gets (CharacterProfile;
			# not saved): the per-model switches only act on their own.
			"model": CharacterProfile.model_id = kv[1]
	AIBrain.offball_flow = flow
	for s: StringName in STATES:
		_acc[s] = _blank()
	HighlightPrefs.transient = true
	# Loaded first, then off: a measurement must not write over the saved match.
	HighlightPrefs.full_match()
	HighlightPrefs._full_match = false
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	if human != null:
		var slot: int = (_game.get("_home_players") as Array).find(human)
		human.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
			_game.call("_kickoff_slot", slot, 1.0, Tuning.Team.HOME)))
		ControlMode.set_controlled_player(Tuning.Team.HOME, null)
	_ball = _game.get("_ball") as Ball


func _physics_process(delta: float) -> void:
	var now := Time.get_ticks_usec()
	if _last_usec != 0 and _sim > 5.0:
		_frame_usec.append(now - _last_usec)
	_last_usec = now
	_sim += delta
	if _ball != null:
		_sample()
	if _sim >= _seconds:
		_report()
		set_physics_process(false)
		get_tree().quit()


func _sample() -> void:
	var holder := _ball.holder() as PlayerController
	var stoppage := holder == null and _ball.is_held
	var ball_pos := _ball.global_position
	var players := PlayerRegistry.all()
	for p in players:
		if p.is_ragdolled():
			continue
		var state: StringName
		if stoppage:
			state = &"stop"
		elif holder == null:
			state = &"loose"
		else:
			state = &"own" if holder.team == p.team else &"opp"
		if p == holder or (p.is_ruck_contestant() and (state == &"stop" or p.ruck_contest_locked())):
			continue
		var st: Dictionary = _acc[state]
		st.n += 1
		var v := p.speed()
		st.speed += v
		var standing := v < STAND_SPEED
		if standing:
			st.stand += 1
		elif v < WALK_SPEED:
			st.walk += 1
		else:
			st.move += 1
		var to_ball := ball_pos - p.global_position
		to_ball.y = 0.0
		var fwd := -p.global_transform.basis.z
		fwd.y = 0.0
		if to_ball.length_squared() > 0.25 and fwd.length_squared() > 0.0001:
			var facing := rad_to_deg(fwd.angle_to(to_ball))
			if facing <= FACE_DEG:
				st.face += 1
				if standing:
					st.sface += 1
			if standing:
				st.stand_face_n += 1
		var near := SpatialQuery.nearest_opponent_distance(p)
		if near <= 3.0:
			st.near3 += 1
		if near <= 6.0:
			st.near6 += 1
		_dist_sum += to_ball.length()
		_dist_n += 1
		if to_ball.length() <= 15.0:
			_near15 += 1
	if holder != null:
		_sup_frames += 1
		for mate in players:
			if mate == holder or mate.team != holder.team or mate.is_ragdolled():
				continue
			var d := Vector2(mate.global_position.x - holder.global_position.x,
				mate.global_position.z - holder.global_position.z).length()
			if d <= 4.0:
				_sup[0] += 1
			if d <= 8.0:
				_sup[1] += 1
			if d <= 12.0:
				_sup[2] += 1
	_shape_t += get_physics_process_delta_time()
	if _shape_t >= 1.0:
		_shape_t = 0.0
		var sums := [0.0, 0.0]
		var counts := [0, 0]
		for p in players:
			var i := 0 if p.team == Tuning.Team.HOME else 1
			sums[i] += p.global_position.x
			counts[i] += 1
		if counts[0] > 0 and counts[1] > 0:
			_shape.append([ball_pos.x, sums[0] / counts[0], sums[1] / counts[1]])


## Least-squares slope and correlation of column `col` of _shape on the ball's X.
func _fit(col: int) -> Vector2:
	var n := _shape.size()
	if n < 3:
		return Vector2.ZERO
	var mx := 0.0
	var my := 0.0
	for s: Array in _shape:
		mx += s[0]
		my += s[col]
	mx /= n
	my /= n
	var sxx := 0.0
	var syy := 0.0
	var sxy := 0.0
	for s: Array in _shape:
		sxx += (s[0] - mx) * (s[0] - mx)
		syy += (s[col] - my) * (s[col] - my)
		sxy += (s[0] - mx) * (s[col] - my)
	if sxx < 0.0001 or syy < 0.0001:
		return Vector2.ZERO
	return Vector2(sxy / sxx, sxy / sqrt(sxx * syy))


func _report() -> void:
	var line := "OFF_BALL seconds=%d flow=%s%s" % [int(_seconds), AIBrain.offball_flow,
		(" tag=" + _tag) if _tag != "" else ""]
	var all := _blank()
	for s: StringName in STATES:
		var st: Dictionary = _acc[s]
		for key: String in st:
			all[key] += st[key]
		line += "  %s[n=%d stand=%.0f%% walk=%.0f%% move=%.0f%% speed=%.2f face=%.0f%% sface=%.0f%% near3=%.0f%% near6=%.0f%%]" % [
			s, st.n, _pct(st.stand, st.n), _pct(st.walk, st.n), _pct(st.move, st.n),
			st.speed / maxf(st.n, 1.0), _pct(st.face, st.n), _pct(st.sface, st.stand_face_n),
			_pct(st.near3, st.n), _pct(st.near6, st.n)]
	line += "  ALL[stand=%.0f%% walk=%.0f%% move=%.0f%% speed=%.2f face=%.0f%% near3=%.0f%%]" % [
		_pct(all.stand, all.n), _pct(all.walk, all.n), _pct(all.move, all.n),
		all.speed / maxf(all.n, 1.0), _pct(all.face, all.n), _pct(all.near3, all.n)]
	var frames := maxf(_sup_frames, 1.0)
	line += "  sup4=%.2f sup8=%.2f sup12=%.2f" % [_sup[0] / frames, _sup[1] / frames, _sup[2] / frames]
	var home := _fit(1)
	var away := _fit(2)
	line += "  shape_slope=%.2f shape_r=%.2f" % [(home.x + away.x) * 0.5, (home.y + away.y) * 0.5]
	line += "  ball_dist=%.1f within15=%.0f%%" % [_dist_sum / maxf(_dist_n, 1.0), _pct(_near15, _dist_n)]
	var kicks: int = MatchState.kicks[Tuning.Team.HOME] + MatchState.kicks[Tuning.Team.AWAY]
	var hballs: int = MatchState.handballs[Tuning.Team.HOME] + MatchState.handballs[Tuning.Team.AWAY]
	var marks: int = MatchState.marks[Tuning.Team.HOME] + MatchState.marks[Tuning.Team.AWAY]
	var tackles: int = MatchState.tackles[Tuning.Team.HOME] + MatchState.tackles[Tuning.Team.AWAY]
	var goals: int = MatchState.goals[Tuning.Team.HOME] + MatchState.goals[Tuning.Team.AWAY]
	var behinds: int = MatchState.behinds[Tuning.Team.HOME] + MatchState.behinds[Tuning.Team.AWAY]
	line += "  kicks=%d handballs=%d marks=%d tackles=%d goals=%d behinds=%d" % [kicks, hballs, marks, tackles, goals, behinds]
	line += "  hb_per_kick=%.2f marks_per_disp=%.2f tackles_per_kick=%.2f" % [
		float(hballs) / maxf(kicks, 1.0), float(marks) / maxf(kicks + hballs, 1.0),
		float(tackles) / maxf(kicks, 1.0)]
	if _frame_usec.size() > 10:
		var sorted := Array(_frame_usec)
		sorted.sort()
		var total := 0
		for u: int in sorted:
			total += u
		line += "  frame_ms_mean=%.2f frame_ms_p95=%.2f" % [
			total / float(sorted.size()) / 1000.0, float(sorted[int(sorted.size() * 0.95)]) / 1000.0]
	print(line)


static func _pct(a: int, b: int) -> float:
	return 100.0 * a / maxf(b, 1.0)
